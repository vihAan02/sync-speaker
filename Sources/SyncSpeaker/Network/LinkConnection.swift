import Foundation
import Network

/// One framed TCP connection between leader and follower.
final class LinkConnection: @unchecked Sendable {
    enum Event {
        case ready
        case control(ControlMessage)
        case audio(Data)
        case closed
    }

    let id = UUID()
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onEvent: @Sendable (LinkConnection, Event) -> Void
    private let lock = NSLock()
    private var pendingBytes = 0
    private var closed = false

    /// Audio frames are skipped while this many bytes are still unsent (receiver zero-fills the gap).
    static let audioBackpressureBytes = 1_500_000

    init(connection: NWConnection, queue: DispatchQueue, onEvent: @escaping @Sendable (LinkConnection, Event) -> Void) {
        self.connection = connection
        self.queue = queue
        self.onEvent = onEvent
    }

    /// - Parameter peerToPeer: also use AWDL, the direct Mac-to-Mac Wi-Fi link AirDrop uses.
    static func tcpParameters(peerToPeer: Bool = true) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        let params = NWParameters(tls: nil, tcp: tcp)
        params.serviceClass = .interactiveVoice
        params.includePeerToPeer = peerToPeer
        return params
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onEvent(self, .ready)
                self.readPrefix()
            case .failed, .cancelled, .waiting:
                self.finish()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func cancel() {
        connection.cancel()
    }

    /// The remote host, once connected.
    var remoteHost: NWEndpoint.Host? {
        if case .hostPort(let host, _) = connection.currentPath?.remoteEndpoint { return host }
        if case .hostPort(let host, _) = connection.endpoint { return host }
        return nil
    }

    /// The interface carrying the connection, once connected (`awdl0` for peer-to-peer Wi-Fi).
    var interface: NWInterface? {
        connection.currentPath?.availableInterfaces.first
    }

    /// The devices are talking directly over peer-to-peer Wi-Fi, not through the network.
    var isDirect: Bool {
        interface?.name.hasPrefix("awdl") == true
    }

    func send(_ message: ControlMessage) {
        guard let payload = try? JSONEncoder().encode(message) else { return }
        write(.control, payload)
    }

    func sendAudio(_ payload: Data) {
        if lock.withLock({ pendingBytes > Self.audioBackpressureBytes }) { return }
        write(.audio, payload)
    }

    private func write(_ type: LinkFrame.FrameType, _ payload: Data) {
        let frame = LinkFrame.encode(type, payload: payload)
        lock.withLock { pendingBytes += frame.count }
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.lock.withLock { self.pendingBytes -= frame.count }
            if error != nil { self.finish() }
        })
    }

    private func finish() {
        let first = lock.withLock {
            defer { closed = true }
            return !closed
        }
        guard first else { return }
        connection.cancel()
        onEvent(self, .closed)
    }

    private func read(_ count: Int, then body: @escaping @Sendable (LinkConnection, Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self else { return }
            guard error == nil, let data, data.count == count else { return self.finish() }
            body(self, data)
        }
    }

    private func readPrefix() {
        read(LinkFrame.prefixSize) { link, data in
            guard let length = LinkFrame.length(fromPrefix: data) else { return link.finish() }
            link.read(length) { link, frame in
                let payload = Data(frame.dropFirst())
                switch LinkFrame.FrameType(rawValue: frame[frame.startIndex]) {
                case .control:
                    if let message = try? JSONDecoder().decode(ControlMessage.self, from: payload) {
                        link.onEvent(link, .control(message))
                    }
                case .audio:
                    link.onEvent(link, .audio(payload))
                case nil:
                    break
                }
                link.readPrefix()
            }
        }
    }
}
