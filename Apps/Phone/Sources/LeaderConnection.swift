import Foundation
import Network
import Observation

/// A leader Mac found on the LAN.
struct DiscoveredLeader: Identifiable, Hashable {
    var id: String { host }
    var name: String
    var host: String
    var httpPort: Int
}

/// A speaker that can be placed in the room.
struct RoomSpeaker: Identifiable, Equatable {
    var id: SpeakerID
    var name: String
    var kind: SpeakerKind
}

/// Finds leaders over Bonjour and holds the `/ws/phone` WebSocket.
@MainActor
@Observable
final class LeaderConnection {
    enum Status { case disconnected, connecting, connected }

    private(set) var leaders: [DiscoveredLeader] = []
    private(set) var status = Status.disconnected
    private(set) var state: UIState?
    private(set) var current: DiscoveredLeader?
    /// Why the last attempt failed; shown while retrying, cleared once connected.
    private(set) var lastError: String?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.default
        // Fail fast on the LAN instead of the 60 s default; the leader pushes state every 500 ms once open.
        config.timeoutIntervalForRequest = 5
        return URLSession(configuration: config)
    }()
    @ObservationIgnored private var reconnectWork: Task<Void, Never>?

    var isConnected: Bool { status == .connected }

    /// The connected speakers. Until the leader has answered, the smallest set there can be: two Macs.
    var speakers: [RoomSpeaker] {
        state?.speakers.filter(\.connected).map {
            RoomSpeaker(id: $0.id, name: $0.removable ? $0.device ?? $0.name : $0.name, kind: $0.kind)
        } ?? [SpeakerID.a, .b].map { RoomSpeaker(id: $0, name: "Mac \($0.rawValue)", kind: .mac) }
    }

    /// What the leader has a speaker play; nil while not connected to it.
    func render(of speaker: SpeakerID) -> SpeakerRender? {
        isConnected ? state?.speakers.first { $0.id == speaker }?.target : nil
    }

    /// Called each time the WebSocket opens, so the phone can resend its room to the leader.
    @ObservationIgnored var onConnected: (@MainActor () -> Void)?

    var webURL: URL? {
        current.flatMap { URL(string: "http://\($0.host):\($0.httpPort)") }
    }

    func startBrowsing() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: SyncConstants.bonjourType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found: [DiscoveredLeader] = results.compactMap { result in
                guard case .bonjour(let txt) = result.metadata, txt["role"] == "leader",
                      case .service(let name, _, _, _) = result.endpoint else { return nil }
                let host = txt["host"] ?? "\(name).local"
                return DiscoveredLeader(name: name, host: host, httpPort: Int(txt["http"] ?? "") ?? Int(SyncConstants.httpPort))
            }
            Task { @MainActor in
                guard let self else { return }
                self.leaders = found
                // Auto-connect to the only leader on the network.
                if self.current == nil, found.count == 1 { self.connect(to: found[0]) }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func connect(to leader: DiscoveredLeader) {
        lastError = nil
        open(leader)
    }

    private func open(_ leader: DiscoveredLeader) {
        reconnectWork?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        current = leader
        status = .connecting
        guard let url = URL(string: "ws://\(leader.host):\(leader.httpPort)/ws/phone") else { return }
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive(on: task)
    }

    func connect(manualHost: String) {
        let host = manualHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        connect(to: DiscoveredLeader(name: host, host: host, httpPort: Int(SyncConstants.httpPort)))
    }

    func send(_ message: PhoneMessage) {
        guard let task, let data = try? JSONEncoder().encode(message) else { return }
        task.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.task === task else { return }
                switch result {
                case .success(let message):
                    if !self.isConnected {
                        self.status = .connected
                        self.lastError = nil
                        self.onConnected?()
                    }
                    if case .string(let text) = message,
                       let message = try? JSONDecoder().decode([String: UIState].self, from: Data(text.utf8)) {
                        self.state = message["state"]
                    }
                    self.receive(on: task)
                case .failure(let error):
                    self.lastError = Self.describe(error, host: self.current?.host)
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() {
        guard let leader = current else { return }
        status = .connecting
        reconnectWork?.cancel()
        reconnectWork = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.open(leader)
        }
    }

    private static func describe(_ error: Error, host: String?) -> String {
        let host = host ?? "the Mac"
        return switch (error as? URLError)?.code {
        case .cannotConnectToHost: "\(host) refused the connection. Is SyncSpeaker running as leader there?"
        case .cannotFindHost, .dnsLookupFailed: "Can't find \(host) on this network."
        case .timedOut: "\(host) didn't answer. Check that both devices are on the same network."
        case .notConnectedToInternet: "This iPhone isn't on a network."
        default: error.localizedDescription
        }
    }
}
