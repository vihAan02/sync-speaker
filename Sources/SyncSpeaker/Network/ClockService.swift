import Foundation
import Network

/// UDP parameters for clock pings. Peer-to-peer lets them run over AWDL, the direct Mac-to-Mac Wi-Fi
/// link AirDrop uses, so sync still works on networks that keep devices from reaching each other.
private func clockParameters() -> NWParameters {
    let params = NWParameters.udp
    params.serviceClass = .interactiveVoice
    params.includePeerToPeer = true
    return params
}

/// Leader: answers clock pings. Each follower's pings arrive on their own UDP flow.
final class ClockServer: @unchecked Sendable {
    /// Called when the listener stops working after a successful `start`, and with nil when it recovers.
    var onProblem: (@Sendable (String?) -> Void)?

    private let queue = DispatchQueue(label: "syncspeaker.clock.server", qos: .userInteractive)
    private var listener: NWListener?
    private var sweep: DispatchSourceTimer?
    /// Open flows and when each last carried a ping; touched only on `queue`.
    private var flows: [ObjectIdentifier: (connection: NWConnection, lastNs: Int64)] = [:]

    /// Returns once the port is bound; throws if it is taken.
    func start(port: UInt16 = SyncConstants.clockPort) throws {
        listener = try ListenerStartup.start(port: port, on: queue, onProblem: { [onProblem] in onProblem?($0) }) { port in
            let listener = try NWListener(using: clockParameters(), on: port)
            // A listener only takes part in peer-to-peer Wi-Fi if it advertises a service. Nobody browses for this one.
            listener.service = NWListener.Service(type: SyncConstants.clockBonjourType)
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            return listener
        }

        // A follower that restarts opens a new flow; drop flows that have gone quiet.
        sweep = repeatingTimer(every: 5, on: queue) { [weak self] in
            guard let self else { return }
            let cutoff = HostClock.nowNs() - 5_000_000_000
            for (id, flow) in self.flows where flow.lastNs < cutoff {
                flow.connection.cancel()
                self.flows[id] = nil
            }
        }
    }

    func stop() {
        queue.async {
            self.sweep?.cancel()
            self.sweep = nil
            self.listener?.cancel()
            self.listener = nil
            self.flows.values.forEach { $0.connection.cancel() }
            self.flows.removeAll()
        }
    }

    private func serve(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        flows[id] = (connection, HostClock.nowNs())
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.flows[id] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t2 = HostClock.nowNs()
            guard let self, error == nil else { return connection.cancel() }
            if let data, var packet = ClockPacket.decode(data), packet.kind == .ping {
                self.flows[ObjectIdentifier(connection)]?.lastNs = t2
                packet.kind = .pong
                packet.t2 = t2
                packet.t3 = HostClock.nowNs()
                connection.send(content: packet.encoded(), completion: .idempotent)
            }
            self.receive(on: connection)
        }
    }
}

/// Follower: pings the leader 10×/s and publishes an updated cluster clock map.
final class ClockClient: @unchecked Sendable {
    /// Called with every new clock map, and with nil when the old one no longer applies.
    var onUpdate: (@Sendable (ClockMap?, ClockStats) -> Void)?

    /// Without any pong for this long, the flow is replaced.
    private static let deadFlowNs: Int64 = 3_000_000_000

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "syncspeaker.clock.client", qos: .userInteractive)
    private var estimator = ClockEstimator()
    private var connection: NWConnection?
    /// When the current flow was opened or last carried a pong.
    private var aliveNs: Int64 = 0
    /// Flows opened since the last pong.
    private var attempts = 0
    private var timer: DispatchSourceTimer?
    private var leader: LinkClient.LeaderPath?
    private var port = SyncConstants.clockPort
    private var seq: UInt64 = 0
    private var sentNs: Int64 = 0

    /// Pings the leader over the interface its link runs on (Wi-Fi, AWDL…), the same path as the audio.
    func start(_ leader: LinkClient.LeaderPath, port: UInt16 = SyncConstants.clockPort) {
        queue.async {
            self.teardown()
            // After a handover it is still the same leader, so the clock measured so far holds.
            if !leader.isHandover { self.resetClock() }
            self.leader = leader
            self.port = port
            self.attempts = 0
            self.open()
        }
    }

    func stop() {
        queue.async {
            self.leader = nil
            self.teardown()
            self.resetClock()
        }
    }

    private func resetClock() {
        estimator = ClockEstimator()
        onUpdate?(nil, estimator.stats)
    }

    private func open() {
        guard let leader else { return }
        let params = clockParameters()
        // Every other attempt lets the system route the pings, in case this interface is the problem.
        if let interface = leader.interface, attempts.isMultiple(of: 2) { params.requiredInterface = interface }
        attempts += 1
        let connection = NWConnection(host: leader.host, port: NWEndpoint.Port(rawValue: port)!, using: params)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection, case .failed = state else { return }
            // The path went away (Wi-Fi or AWDL dropped).
            self.reopen(after: 1)
        }
        self.connection = connection
        aliveNs = HostClock.nowNs()
        connection.start(queue: queue)
        receive(on: connection)

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.ping(on: connection) }
        timer.resume()
        self.timer = timer
    }

    /// Replaces the current flow. The clock carries over: it is still the same leader.
    private func reopen(after seconds: Double) {
        teardown()
        queue.asyncAfter(deadline: .now() + seconds) { if self.connection == nil { self.open() } }
    }

    private func teardown() {
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
    }

    private func ping(on connection: NWConnection) {
        guard self.connection === connection else { return }
        // UDP can go quiet without ever failing, e.g. when the address or interface changed under it.
        if HostClock.nowNs() - aliveNs > Self.deadFlowNs { return reopen(after: 0) }
        guard connection.state == .ready else { return }
        seq += 1
        sentNs = HostClock.nowNs()
        connection.send(content: ClockPacket(kind: .ping, seq: seq, t1: HostClock.nowNs()).encoded(), completion: .idempotent)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t4 = HostClock.nowNs()
            guard let self, self.connection === connection else { return }
            // A pong can arrive together with an error, so look at the data either way.
            if let data { self.handle(data, t4: t4) }
            if error != nil {
                // E.g. "connection refused" while the leader restarts. The error can stick to the flow: replace it.
                self.reopen(after: 1)
            } else {
                self.receive(on: connection)
            }
        }
    }

    private func handle(_ data: Data, t4: Int64) {
        guard let pong = ClockPacket.decode(data), pong.kind == .pong else { return }
        aliveNs = t4
        attempts = 0
        // Measure only with the pong to the latest ping, and only if it came back before the next ping.
        guard pong.seq == seq, t4 - sentNs < 95_000_000,
              estimator.add(.init(t1: pong.t1, t2: pong.t2, t3: pong.t3, t4: t4)), let map = estimator.map else { return }
        onUpdate?(map, estimator.stats)
    }
}

func repeatingTimer(every seconds: Double, on queue: DispatchQueue = .global(qos: .userInitiated),
                    _ body: @escaping @Sendable () -> Void) -> DispatchSourceTimer {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + seconds, repeating: seconds, leeway: .milliseconds(5))
    timer.setEventHandler(handler: body)
    timer.resume()
    return timer
}
