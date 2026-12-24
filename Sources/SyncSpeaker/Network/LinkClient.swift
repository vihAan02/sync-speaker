import Foundation
import Network

/// Follower side: finds the leader over Bonjour (or a fixed host), keeps the link up, reconnects.
final class LinkClient: @unchecked Sendable {
    enum State: Equatable {
        /// Looking for `leader`, or for any leader if nil. `others` are in range but are not the saved one.
        case searching(LeaderIdentity?, others: [LeaderIdentity] = [])
        /// There are leaders to join, but the user has to pick one.
        case choosing([LeaderIdentity])
        case connecting(String)
        case connected(String)

        /// For the menu.
        var text: String {
            switch self {
            case .searching(let leader, _): "searching for \(leader?.name ?? "leader")…"
            case .choosing: "several leaders nearby, choose one"
            case .connecting(let name): "connecting to \(name)…"
            case .connected(let name): "connected to \(name)"
            }
        }
    }

    struct LeaderPath {
        var host: NWEndpoint.Host
        /// Wi-Fi, Ethernet, or `awdl0` when the Macs talk directly over peer-to-peer Wi-Fi.
        var interface: NWInterface?
        /// The link moved to another network without losing the leader.
        var isHandover = false
    }

    var onControl: (@Sendable (ControlMessage) -> Void)?
    var onAudio: (@Sendable (Data) -> Void)?
    /// Called with the path to the leader when connected, nil when disconnected.
    var onLeader: (@Sendable (LeaderPath?) -> Void)?
    /// Called with the leader to save, so that only this one is joined from now on.
    var onPaired: (@Sendable (LeaderIdentity) -> Void)?
    var onStateChange: (@Sendable (State) -> Void)?

    private typealias Found = (leader: LeaderIdentity, endpoint: NWEndpoint)

    /// How long to look for a second leader before joining the only one found.
    private static let settleSeconds = 1.5
    /// How long both links stay open in a handover, so that no audio on its way is lost.
    private static let handoverOverlapSeconds = 0.5
    private static let handoverTimeoutSeconds = 10.0
    private static let handoverRetrySeconds = 30.0

    private let queue = DispatchQueue(label: "syncspeaker.link.client", qos: .userInteractive)
    private let hello: NodeHello
    private let fixedHost: String?
    // The fields below are touched only on `queue`.
    private var savedLeader: LeaderIdentity?
    private var browser: NWBrowser?
    /// Tells callbacks of the current browser from those of an earlier one.
    private var browseID = 0
    private var found: [Found] = []
    private var settled = false
    /// Set once several leaders were seen: the last one standing is then not joined by itself.
    private var askFirst = false
    private var link: LinkConnection?
    /// The leader on the other end of `link`; nil with a fixed host.
    private var leader: LeaderIdentity?
    /// A second link to the same leader over the normal network, about to replace a direct one.
    private var candidate: LinkConnection?
    /// The link just replaced by `candidate`, delivering its last audio.
    private var retiring: LinkConnection?
    private var running = false
    private var state: State {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    /// - Parameter savedLeader: the only leader to join. If nil, joins the one in range, or asks if there are several.
    init(hello: NodeHello, fixedHost: String?, savedLeader: LeaderIdentity? = nil) {
        self.hello = hello
        self.fixedHost = fixedHost
        self.savedLeader = savedLeader
        state = .searching(savedLeader)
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
            self.stopBrowsing()
            for link in [self.link, self.candidate, self.retiring] { link?.cancel() }
            (self.link, self.candidate, self.retiring) = (nil, nil, nil)
        }
    }

    func send(_ message: ControlMessage) {
        queue.async { self.link?.send(message) }
    }

    private func connectNext() {
        guard running, link == nil else { return }
        if let fixedHost {
            connect(to: .hostPort(host: NWEndpoint.Host(fixedHost), port: NWEndpoint.Port(rawValue: SyncConstants.linkPort)!),
                    leader: nil, label: fixedHost)
        } else {
            findLeader()
        }
    }

    // MARK: Finding the leader

    /// Peer-to-peer browsing also finds the leader over AWDL, on networks that block device-to-device traffic.
    private func browse(peerToPeer: Bool, _ onChange: @escaping @Sendable ([Found]) -> Void) {
        stopBrowsing()
        let id = browseID
        let params = NWParameters.tcp
        params.includePeerToPeer = peerToPeer
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: SyncConstants.bonjourType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.running, self.browseID == id else { return }
            onChange(Self.leaders(in: results))
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func stopBrowsing() {
        browseID += 1
        browser?.cancel()
        browser = nil
    }

    private static func leaders(in results: Set<NWBrowser.Result>) -> [Found] {
        var seen = Set<String>()
        return results.compactMap { result -> Found? in
            guard case .bonjour(let txt) = result.metadata, txt["role"] == "leader",
                  case .service(let name, _, _, _) = result.endpoint else { return nil }
            return (LeaderIdentity(id: txt["id"] ?? name, name: name), result.endpoint)
        }
        .sorted { ($0.leader.name, $0.leader.id) < ($1.leader.name, $1.leader.id) }
        .filter { seen.insert($0.leader.id).inserted }
    }

    private func findLeader() {
        state = .searching(savedLeader)
        settled = false
        found = []
        browse(peerToPeer: true) { [weak self] found in
            guard let self, self.link == nil else { return }
            if self.found.isEmpty, !found.isEmpty { self.settle() }
            self.found = found
            if self.savedLeader == nil, found.count > 1 { self.askFirst = true }
            self.pickLeader()
        }
    }

    private func settle() {
        let id = browseID
        queue.asyncAfter(deadline: .now() + Self.settleSeconds) {
            guard self.running, self.browseID == id, self.link == nil else { return }
            self.settled = true
            self.pickLeader()
        }
    }

    private func pickLeader() {
        switch Pairing.leader(found: found.map(\.leader), saved: savedLeader, askFirst: askFirst) {
        case .wait(let others):
            state = .searching(savedLeader, others: others)
        case .ask(let leaders):
            state = .choosing(leaders)
        case .join(let leader):
            // Leaders show up one by one: an unknown one may not be the only one yet.
            guard savedLeader != nil || settled, let match = found.first(where: { $0.leader == leader }) else { return }
            stopBrowsing()
            connect(to: match.endpoint, leader: leader, label: leader.name)
        }
    }

    // MARK: Link

    private func connect(to endpoint: NWEndpoint, leader: LeaderIdentity?, label: String) {
        state = .connecting(label)
        self.leader = leader
        let link = makeLink(to: endpoint, label: label, peerToPeer: true)
        self.link = link
        link.start()
    }

    private func makeLink(to endpoint: NWEndpoint, label: String, peerToPeer: Bool) -> LinkConnection {
        let nw = NWConnection(to: endpoint, using: LinkConnection.tcpParameters(peerToPeer: peerToPeer))
        return LinkConnection(connection: nw, queue: queue) { [weak self] link, event in
            guard let self else { return }
            switch event {
            case .ready:
                if self.link === link {
                    self.linkReady(link, label: label, isHandover: false)
                } else if self.candidate === link {
                    self.handOver(to: link, label: label)
                }
            case .control(let message):
                if self.link === link { self.onControl?(message) }
            case .audio(let data):
                if self.link === link || self.retiring === link { self.onAudio?(data) }
            case .closed:
                self.queue.async { self.linkClosed(link) }
            }
        }
    }

    private func linkReady(_ link: LinkConnection, label: String, isHandover: Bool) {
        link.send(.hello(hello))
        state = .connected(link.isDirect ? "\(label) (direct Wi-Fi)" : label)
        onLeader?(link.remoteHost.map { LeaderPath(host: $0, interface: link.interface, isHandover: isHandover) })
        if let leader, leader != savedLeader {
            savedLeader = leader
            onPaired?(leader)
        }
        if link.isDirect { watchForNetwork() }
    }

    private func linkClosed(_ link: LinkConnection) {
        if retiring === link { retiring = nil }
        if candidate === link {
            candidate = nil
            queue.asyncAfter(deadline: .now() + Self.handoverRetrySeconds) { self.tryHandover() }
        }
        guard self.link === link else { return }
        self.link = nil
        candidate?.cancel()
        candidate = nil
        stopBrowsing()
        onLeader?(nil)
        state = .searching(savedLeader)
        queue.asyncAfter(deadline: .now() + 2) { self.connectNext() }
    }

    // MARK: Handover from direct Wi-Fi to the network

    /// A TCP connection never changes interface. So while the link is direct, which has short range and shares
    /// the radio with normal Wi-Fi, keep looking for the same leader on the network, e.g. once the router is back.
    private func watchForNetwork() {
        guard let leader else { return }
        found = []
        browse(peerToPeer: false) { [weak self] found in
            self?.found = found.filter { $0.leader.id == leader.id }
            self?.tryHandover()
        }
    }

    private func tryHandover() {
        guard running, candidate == nil, let link, link.isDirect, let match = found.first else { return }
        let candidate = makeLink(to: match.endpoint, label: match.leader.name, peerToPeer: false)
        self.candidate = candidate
        candidate.start()
        // The network may show the leader but still block connections to it.
        queue.asyncAfter(deadline: .now() + Self.handoverTimeoutSeconds) {
            if self.candidate === candidate { candidate.cancel() }
        }
    }

    private func handOver(to link: LinkConnection, label: String) {
        guard let old = self.link, !link.isDirect else { return link.cancel() }
        candidate = nil
        stopBrowsing()
        retiring = old
        self.link = link
        linkReady(link, label: label, isHandover: true)
        queue.asyncAfter(deadline: .now() + Self.handoverOverlapSeconds) { old.cancel() }
    }
}
