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
    private let queue = DispatchQueue(label: "syncspeaker.clock.server", qos: .userInteractive)
    private var listener: NWListener?
    private var sweep: DispatchSourceTimer?
    /// Open flows and when each last carried a ping; touched only on `queue`.
    private var flows: [ObjectIdentifier: (connection: NWConnection, lastNs: Int64)] = [:]

    public init() {}

    public func start(port: UInt16 = SyncConstants.clockPort) throws {
        let listener = try NWListener(using: ClockTransport.parameters(), on: NWEndpoint.Port(rawValue: port)!)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
        self.listener = listener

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
    public var onUpdate: (@Sendable (ClockMap, ClockEstimator.Stats) -> Void)?

    private let queue = DispatchQueue(label: "syncspeaker.clock.client", qos: .userInteractive)
    private let lock = NSLock()
    private var estimator = ClockEstimator()
    // The fields below are touched only on `queue`.
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var target: (host: NWEndpoint.Host, interface: NWInterface?, port: UInt16)?
    private var seq: UInt64 = 0
    private var sentNs: Int64 = 0

    public init() {}

    public var stats: ClockEstimator.Stats { lock.withLock { estimator.stats } }
    public var map: ClockMap? { lock.withLock { estimator.map } }

    /// Pings `host`. Pass the interface the link to the leader runs on (Wi-Fi, AWDL…) to keep
    /// the pings on the same path as the audio.
    public func start(host: NWEndpoint.Host, interface: NWInterface? = nil, port: UInt16 = SyncConstants.clockPort) {
        queue.async {
            self.teardown()
            self.lock.withLock { self.estimator.reset() }
            self.target = (host, interface, port)
            self.open()
        }
    }

    public func stop() {
        queue.async {
            self.target = nil
            self.teardown()
        }
    }

    private func open() {
        guard let target else { return }
        let params = ClockTransport.parameters()
        if let interface = target.interface { params.requiredInterface = interface }
        let connection = NWConnection(host: target.host, port: NWEndpoint.Port(rawValue: target.port)!, using: params)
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
        let ping = ClockPacket(kind: .ping, seq: seq, t1: HostClock.nowNs()).encoded()
        connection.send(content: Data(ping), completion: .idempotent)
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            let t4 = HostClock.nowNs()
            guard let self, self.connection === connection else { return }
            // ICMP "port unreachable" while the leader restarts surfaces as an error: keep listening.
            if error == nil, let data,
               let pong = data.withUnsafeBytes({ ClockPacket(bytes: $0) }),
               // Only the pong to the latest ping, and only if it came back before the next ping.
               pong.kind == .pong, pong.seq == self.seq, t4 - self.sentNs < 95_000_000 {
                let exchange = ClockEstimator.Exchange(t1: pong.t1, t2: pong.t2, t3: pong.t3, t4: t4)
                let update = self.lock.withLock { () -> (ClockMap, ClockEstimator.Stats)? in
                    guard self.estimator.add(exchange), let map = self.estimator.map else { return nil }
                    return (map, self.estimator.stats)
                }
                if let update { self.onUpdate?(update.0, update.1) }
            }
            switch connection.state {
            case .cancelled, .failed: return
            default: break
            }
            if error != nil {
                // Don't spin on a flow that keeps erroring (leader not up yet).
                self.queue.asyncAfter(deadline: .now() + .milliseconds(50)) { self.receive(on: connection) }
            } else {
                self.receive(on: connection)
            }
        }
    }
}
