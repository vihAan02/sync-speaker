import Foundation
import Network
import SyncProtocol

/// Follower side: finds the leader over Bonjour (or a fixed host), keeps the link up, reconnects.
public final class LinkClient: @unchecked Sendable {
    public enum State: Sendable, Equatable {
        case searching
        case connecting(String)
        case connected(String)
    }

    public var onControl: (@Sendable (ControlMessage) -> Void)?
    public var onAudio: (@Sendable (Data) -> Void)?
    /// Called with the leader's address and the interface the link runs on when connected, nil when disconnected.
    public var onLeader: (@Sendable (LeaderPath?) -> Void)?

    public struct LeaderPath: Sendable {
        public var host: NWEndpoint.Host
        /// Wi-Fi, Ethernet, or `awdl0` when the Macs talk directly over peer-to-peer Wi-Fi.
        public var interface: NWInterface?
    }
    public var onStateChange: (@Sendable (State) -> Void)?

    private let queue = DispatchQueue(label: "syncspeaker.link.client", qos: .userInteractive)
    private let hello: NodeHello
    private let fixedHost: String?
    private var browser: NWBrowser?
    private var link: LinkConnection?
    private var running = false
    public private(set) var state: State = .searching {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public init(hello: NodeHello, fixedHost: String? = nil) {
        self.hello = hello
        self.fixedHost = fixedHost
    }

    public func start() {
        queue.async {
            self.running = true
            self.connectNext()
        }
    }

    public func stop() {
        queue.async {
            self.running = false
            self.browser?.cancel()
            self.browser = nil
            self.link?.cancel()
            self.link = nil
        }
    }

    public func send(_ message: ControlMessage) {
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
        state = .searching
        // Peer-to-peer browsing also finds the leader over AWDL, on networks that block device-to-device traffic.
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: SyncConstants.bonjourType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.link == nil else { return }
            let leader = results.first { result in
                if case .bonjour(let txt) = result.metadata { return txt["role"] == "leader" }
                return false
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
        state = .connecting(label)
        let nw = NWConnection(to: endpoint, using: LinkConnection.tcpParameters())
        let link = LinkConnection(connection: nw, queue: queue) { [weak self] link, event in
            guard let self else { return }
            switch event {
            case .ready:
                link.send(.hello(self.hello))
                // AWDL means the Macs are talking directly, not through the router.
                let direct = link.interface?.name.hasPrefix("awdl") == true
                self.state = .connected(direct ? "\(label) (direct Wi-Fi)" : label)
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
                    self.state = .searching
                    self.queue.asyncAfter(deadline: .now() + 2) { self.connectNext() }
                }
            }
        }
        self.link = link
        link.start()
    }
}
