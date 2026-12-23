import Foundation
import Network

/// Leader side: accepts followers and advertises the cluster over Bonjour.
final class LinkServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "syncspeaker.link.server", qos: .userInteractive)
    private let lock = NSLock()
    private var connections: [UUID: (link: LinkConnection, host: FollowerHost?)] = [:]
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
        lock.withLock { connections.values.map(\.link) }.forEach { $0.cancel() }
    }

    /// Devices that have introduced themselves.
    var followers: [FollowerHost] {
        lock.withLock { connections.values.compactMap(\.host) }
    }

    private func accept(_ nw: NWConnection) {
        let link = LinkConnection(connection: nw, queue: queue) { [weak self] link, event in
            guard let self else { return }
            switch event {
            case .control(.hello(let hello)):
                let old = self.lock.withLock { () -> [LinkConnection] in
                    // A device that lost its connection and came back replaces its old self.
                    let old = self.connections.filter { $0.key != link.id && $0.value.host?.id == hello.nodeID }
                    for id in old.keys { self.connections[id] = nil }
                    self.connections[link.id]?.host = FollowerHost(hello: hello, connection: link)
                    return old.values.map(\.link)
                }
                old.forEach { $0.cancel() }
            case .control(let message):
                self.lock.withLock { self.connections[link.id]?.host }?.handle(message)
            case .closed:
                self.lock.withLock { self.connections[link.id] = nil }
            case .ready, .audio:
                break
            }
        }
        lock.withLock { connections[link.id] = (link, nil) }
        link.start()
    }
}
