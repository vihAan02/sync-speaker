import ClockSync
import Foundation
import Network
import SyncProtocol

/// UDP parameters for clock pings. Peer-to-peer lets them run over AWDL, the direct Mac-to-Mac Wi-Fi
/// link AirDrop uses, so sync still works on networks that keep devices from reaching each other.
enum ClockTransport {
    static func parameters() -> NWParameters {
        let params = NWParameters.udp
        params.serviceClass = .interactiveVoice
        params.includePeerToPeer = true
        return params
    }
}

/// Leader: answers clock pings. Each follower's pings arrive on their own UDP flow.
public final class ClockServer: @unchecked Sendable {
    /// Called when the listener stops working after a successful `start`, and with nil when it recovers.
    public var onProblem: (@Sendable (String?) -> Void)?

    private let queue = DispatchQueue(label: "syncspeaker.clock.server", qos: .userInteractive)
    private var listener: NWListener?
    private var sweep: DispatchSourceTimer?
    /// Open flows and when each last carried a ping; touched only on `queue`.
    private var flows: [ObjectIdentifier: (connection: NWConnection, lastNs: Int64)] = [:]

    public init() {}

    /// Returns once the port is bound; throws if it is taken.
    public func start(port: UInt16 = SyncConstants.clockPort) throws {
        listener = try ListenerStartup.start(port: port, on: queue, onProblem: { [onProblem] in onProblem?($0) }) { port in
            let listener = try NWListener(using: ClockTransport.parameters(), on: port)
            // A listener only takes part in peer-to-peer Wi-Fi if it advertises a service. Nobody browses for this one.
            listener.service = NWListener.Service(type: SyncConstants.clockBonjourType)
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            return listener
        }

        // A follower that restarts opens a new flow; drop flows that have gone quiet.
        let sweep = DispatchSource.makeTimerSource(queue: queue)
        sweep.schedule(deadline: .now() + 5, repeating: 5)
        sweep.setEventHandler { [weak self] in
            guard let self else { return }
            let cutoff = HostClock.nowNs() - 5_000_000_000
            for (id, flow) in self.flows where flow.lastNs < cutoff {
                flow.connection.cancel()
                self.flows[id] = nil
            }
        }
        sweep.resume()
        self.sweep = sweep
    }

    public func stop() {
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
            if let data, var packet = data.withUnsafeBytes({ ClockPacket(bytes: $0) }), packet.kind == .ping {
                self.flows[ObjectIdentifier(connection)]?.lastNs = t2
                packet.kind = .pong
                packet.t2 = t2
                packet.t3 = HostClock.nowNs()
                connection.send(content: Data(packet.encoded()), completion: .idempotent)
            }
            self.receive(on: connection)
        }
    }
}

/// Follower: pings the leader 10×/s and publishes an updated cluster clock map.
public final class ClockClient: @unchecked Sendable {
    /// Called with every new clock map, and with nil when the old one no longer applies.
    public var onUpdate: (@Sendable (ClockMap?, ClockEstimator.Stats) -> Void)?

    /// Without a usable pong for this long, the clock no longer counts as synced.
    private static let staleNs: Int64 = 10_000_000_000
    /// Without any pong for this long, the flow is replaced.
    private static let deadFlowNs: Int64 = 3_000_000_000

    private let queue = DispatchQueue(label: "syncspeaker.clock.client", qos: .userInteractive)
    private let lock = NSLock()
    private var estimator = ClockEstimator()
    private var lastSampleNs: Int64 = 0
    // The fields below are touched only on `queue`.
    private var connection: NWConnection?
    /// When the current flow was opened or last carried a pong.
    private var aliveNs: Int64 = 0
    /// Flows opened since the last pong.
    private var attempts = 0
    private var timer: DispatchSourceTimer?
    private var target: (host: NWEndpoint.Host, interface: NWInterface?, port: UInt16)?
    private var seq: UInt64 = 0
    private var sentNs: Int64 = 0

    public init() {}

    public var stats: ClockEstimator.Stats { lock.withLock { estimator.stats } }
    public var map: ClockMap? { lock.withLock { estimator.map } }
    /// Whether there is a clock map that recent pongs still back up.
    public var isSynced: Bool {
        lock.withLock { estimator.map != nil && HostClock.nowNs() - lastSampleNs < Self.staleNs }
    }

    /// Pings `host`. Pass the interface the link to the leader runs on (Wi-Fi, AWDL…) to keep
    /// the pings on the same path as the audio.
    /// - Parameter keepingClock: the host is the leader we already follow, reached another way, so the
    ///   clock measured so far still holds.
    public func start(host: NWEndpoint.Host, interface: NWInterface? = nil, port: UInt16 = SyncConstants.clockPort,
                      keepingClock: Bool = false) {
        queue.async {
            self.teardown()
            if !keepingClock { self.resetClock() }
            self.target = (host, interface, port)
            self.attempts = 0
            self.open()
        }
    }

    public func stop() {
        queue.async {
            self.target = nil
            self.teardown()
            self.resetClock()
        }
    }

    private func resetClock() {
        lock.withLock { estimator.reset() }
        onUpdate?(nil, ClockEstimator.Stats())
    }

    private func open() {
        guard let target else { return }
        let params = ClockTransport.parameters()
        // Every other attempt lets the system route the pings, in case this interface is the problem.
        if let interface = target.interface, attempts.isMultiple(of: 2) { params.requiredInterface = interface }
        attempts += 1
        let connection = NWConnection(host: target.host, port: NWEndpoint.Port(rawValue: target.port)!, using: params)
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
        let ping = ClockPacket(kind: .ping, seq: seq, t1: HostClock.nowNs()).encoded()
        connection.send(content: Data(ping), completion: .idempotent)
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
        guard let pong = data.withUnsafeBytes({ ClockPacket(bytes: $0) }), pong.kind == .pong else { return }
        aliveNs = t4
        attempts = 0
        // Measure only with the pong to the latest ping, and only if it came back before the next ping.
        guard pong.seq == seq, t4 - sentNs < 95_000_000 else { return }
        let exchange = ClockEstimator.Exchange(t1: pong.t1, t2: pong.t2, t3: pong.t3, t4: t4)
        let update = lock.withLock { () -> (ClockMap, ClockEstimator.Stats)? in
            lastSampleNs = t4
            guard estimator.add(exchange), let map = estimator.map else { return nil }
            return (map, estimator.stats)
        }
        if let update { onUpdate?(update.0, update.1) }
    }
}
