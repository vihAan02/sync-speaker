import Foundation
import Network

/// Follower side: finds the leader over Bonjour (or a fixed host), keeps the link up, reconnects.
final class LinkClient: @unchecked Sendable {
    struct LeaderPath {
        var host: NWEndpoint.Host
        /// Wi-Fi, Ethernet, or `awdl0` when the Macs talk directly over peer-to-peer Wi-Fi.
        var interface: NWInterface?
    }

    var onControl: (@Sendable (ControlMessage) -> Void)?
    var onAudio: (@Sendable (Data) -> Void)?
    /// Called with the path to the leader when connected, nil when disconnected.
    var onLeader: (@Sendable (LeaderPath?) -> Void)?
    /// Called with the link's state in words, for the menu.
    var onStatus: (@Sendable (String) -> Void)?

    static let searching = "searching for leader…"

    private let queue = DispatchQueue(label: "syncspeaker.link.client", qos: .userInteractive)
    private let hello: NodeHello
    private let fixedHost: String?
    private var browser: NWBrowser?
    private var link: LinkConnection?
    private var running = false

    init(hello: NodeHello, fixedHost: String?) {
        self.hello = hello
        self.fixedHost = fixedHost
    }

    func start() {
        queue.async {
            self.running = true
            self.connectNext()
        }
    }

    func stop() {
        queue.async {
            self.running = false
            self.browser?.cancel()
            self.browser = nil
            self.link?.cancel()
            self.link = nil
        }
    }

    func send(_ message: ControlMessage) {
        queue.async { self.link?.send(message) }
    }

    private func connectNext() {
        guard running, link == nil else { return }
        if let fixedHost {
            connect(to: .hostPort(host: NWEndpoint.Host(fixedHost), port: NWEndpoint.Port(rawValue: SyncConstants.linkPort)!),
                    label: fixedHost)
        } else {
            browse()
        }
    }

    private func browse() {
        onStatus?(Self.searching)
        // Peer-to-peer browsing also finds the leader over AWDL, on networks that block device-to-device traffic.
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: SyncConstants.bonjourType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.link == nil else { return }
            let leader = results.first {
                if case .bonjour(let txt) = $0.metadata { txt["role"] == "leader" } else { false }
            }
            guard let leader else { return }
            var label = "leader"
            if case .service(let name, _, _, _) = leader.endpoint { label = name }
            self.browser?.cancel()
            self.browser = nil
            self.connect(to: leader.endpoint, label: label)
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func connect(to endpoint: NWEndpoint, label: String) {
        onStatus?("connecting to \(label)…")
        let nw = NWConnection(to: endpoint, using: LinkConnection.tcpParameters())
        let link = LinkConnection(connection: nw, queue: queue) { [weak self] link, event in
            guard let self else { return }
            switch event {
            case .ready:
                link.send(.hello(self.hello))
                // AWDL means the Macs are talking directly, not through the router.
                let direct = link.interface?.name.hasPrefix("awdl") == true
                self.onStatus?("connected to \(label)\(direct ? " (direct Wi-Fi)" : "")")
                self.onLeader?(link.remoteHost.map { LeaderPath(host: $0, interface: link.interface) })
            case .control(let message):
                self.onControl?(message)
            case .audio(let data):
                self.onAudio?(data)
            case .closed:
                self.queue.async {
                    guard self.link === link else { return }
                    self.link = nil
                    self.onLeader?(nil)
                    self.onStatus?(Self.searching)
                    self.queue.asyncAfter(deadline: .now() + 2) { self.connectNext() }
                }
            }
        }
        self.link = link
        link.start()
    }
}
