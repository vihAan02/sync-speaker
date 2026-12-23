import Foundation
import Network

/// Leader side: accepts followers and advertises the cluster over Bonjour.
final class LinkServer: @unchecked Sendable {
    var onControl: (@Sendable (UUID, ControlMessage) -> Void)?
    var onPeersChanged: (@Sendable () -> Void)?

    private let queue = DispatchQueue(label: "syncspeaker.link.server", qos: .userInteractive)
    private let lock = NSLock()
    private var peers: [UUID: (hello: NodeHello?, connection: LinkConnection)] = [:]
    private var listener: NWListener?

    func start(serviceName: String, hostName: String) throws {
        let listener = try NWListener(using: LinkConnection.tcpParameters(), on: NWEndpoint.Port(rawValue: SyncConstants.linkPort)!)
        let txt = NWTXTRecord(["role": "leader", "http": String(SyncConstants.httpPort), "host": hostName])
        listener.service = NWListener.Service(name: serviceName, type: SyncConstants.bonjourType, txtRecord: txt)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
        lock.withLock { peers.values.map(\.connection) }.forEach { $0.cancel() }
    }

    /// Connections that have introduced themselves as followers.
    var followers: [UUID] {
        lock.withLock { peers.filter { $0.value.hello?.role == .follower }.map(\.key) }
    }

    func send(_ message: ControlMessage, to id: UUID) {
        lock.withLock { peers[id] }?.connection.send(message)
    }

    func broadcastAudio(_ payload: Data) {
        lock.withLock { peers.values.map(\.connection) }.forEach { $0.sendAudio(payload) }
    }

    private func accept(_ nw: NWConnection) {
        let link = LinkConnection(connection: nw, queue: queue) { [weak self] link, event in
            guard let self else { return }
            switch event {
            case .control(let message):
                if case .hello(let hello) = message {
                    self.lock.withLock { self.peers[link.id]?.hello = hello }
                    self.onPeersChanged?()
                }
                self.onControl?(link.id, message)
            case .closed:
                self.lock.withLock { self.peers[link.id] = nil }
                self.onPeersChanged?()
            case .ready, .audio:
                break
            }
        }
        lock.withLock { peers[link.id] = (nil, link) }
        link.start()
    }
}
