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
    private let queue = DispatchQueue(label: "syncspeaker.clock.server", qos: .userInteractive)
    private var listener: NWListener?
    private var sweep: DispatchSourceTimer?
    /// Open flows and when each last carried a ping; touched only on `queue`.
    private var flows: [ObjectIdentifier: (connection: NWConnection, lastNs: Int64)] = [:]

    func start() throws {
        let listener = try NWListener(using: clockParameters(), on: NWEndpoint.Port(rawValue: SyncConstants.clockPort)!)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
        self.listener = listener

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
    var onUpdate: (@Sendable (ClockMap, ClockStats) -> Void)?

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "syncspeaker.clock.client", qos: .userInteractive)
    private var estimator = ClockEstimator()
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var leader: LinkClient.LeaderPath?
    private var seq: UInt64 = 0
    private var sentNs: Int64 = 0

    /// Pings the leader over the interface its link runs on (Wi-Fi, AWDL…), the same path as the audio.
    func start(_ leader: LinkClient.LeaderPath) {
        queue.async {
            self.teardown()
            self.estimator = ClockEstimator()
            self.leader = leader
            self.open()
        }
    }

    func stop() {
        queue.async {
            self.leader = nil
            self.teardown()
        }
    }

    private func open() {
        guard let leader else { return }
        let params = clockParameters()
        if let interface = leader.interface { params.requiredInterface = interface }
        let connection = NWConnection(host: leader.host, port: NWEndpoint.Port(rawValue: SyncConstants.clockPort)!, using: params)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.connection === connection, case .failed = state else { return }
            // The path went away (Wi-Fi or AWDL dropped): start a fresh flow shortly.
            self.teardown()
            self.queue.asyncAfter(deadline: .now() + 1) { if self.connection == nil { self.open() } }
        }
        self.connection = connection
        connection.start(queue: queue)
        receive(on: connection)

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.ping(on: connection) }
        timer.resume()
        self.timer = timer
    }

    private func teardown() {
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
    }

    private func ping(on connection: NWConnection) {
        guard self.connection === connection else { return }
        seq += 1
        sentNs = HostClock.nowNs()
        connection.send(content: ClockPacket(kind: .ping, seq: seq, t1: HostClock.nowNs()).encoded(), completion: .idempotent)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t4 = HostClock.nowNs()
            guard let self, self.connection === connection else { return }
            // Only the pong to the latest ping, and only if it came back before the next ping.
            if error == nil, let data, let pong = ClockPacket.decode(data), pong.kind == .pong, pong.seq == self.seq,
               t4 - self.sentNs < 95_000_000,
               self.estimator.add(.init(t1: pong.t1, t2: pong.t2, t3: pong.t3, t4: t4)), let map = self.estimator.map {
                self.onUpdate?(map, self.estimator.stats)
            }
            switch connection.state {
            case .cancelled, .failed: return
            default: break
            }
            // ICMP "port unreachable" while the leader restarts surfaces as an error: keep listening, without
            // spinning on a flow that keeps erroring.
            if error != nil {
                self.queue.asyncAfter(deadline: .now() + .milliseconds(50)) { self.receive(on: connection) }
            } else {
                self.receive(on: connection)
            }
        }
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
