import Foundation
import Network

/// Leader side: accepts followers and advertises the cluster over Bonjour.
final class LinkServer: @unchecked Sendable {
    /// Called when the listener stops working after a successful `start`, and with nil when it recovers.
    var onProblem: (@Sendable (String?) -> Void)?

    /// How long a device's old connection stays open after a new one has replaced it.
    private static let overlapSeconds = 0.5

    private let queue = DispatchQueue(label: "syncspeaker.link.server", qos: .userInteractive)
    private let lock = NSLock()
    private var connections: [UUID: (link: LinkConnection, host: FollowerHost?)] = [:]
    private var listener: NWListener?

    /// Returns once the port is bound; throws if it is taken.
    func start(serviceName: String, nodeID: String, hostName: String) throws {
        listener = try ListenerStartup.start(port: SyncConstants.linkPort, on: queue,
                                             onProblem: { [onProblem] in onProblem?($0) }) { port in
            let listener = try NWListener(using: LinkConnection.tcpParameters(), on: port)
            let txt = NWTXTRecord(["role": "leader", "id": nodeID, "http": String(SyncConstants.httpPort), "host": hostName])
            listener.service = NWListener.Service(name: serviceName, type: SyncConstants.bonjourType, txtRecord: txt)
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            return listener
        }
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
                    // A device that lost its connection and came back, or moved to another network, replaces its old
                    // self. It keeps its status, so that its outputs don't count as gone until it reports in again.
                    let old = self.connections.filter { $0.key != link.id && $0.value.host?.id == hello.nodeID }
                    for id in old.keys { self.connections[id] = nil }
                    let status = old.values.lazy.compactMap { $0.host?.status }.first
                    self.connections[link.id]?.host = FollowerHost(hello: hello, connection: link, status: status)
                    return old.values.map(\.link)
                }
                // Audio keeps going to the old connection until the leader has noticed the new one.
                self.queue.asyncAfter(deadline: .now() + Self.overlapSeconds) { old.forEach { $0.cancel() } }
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
