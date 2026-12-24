import Foundation
import Observation

/// One Mac's part in the pair: `LeaderNode` or `FollowerNode`.
protocol Node: AnyObject, Sendable {
    func start() throws
    func stop()
    /// Status for the menu and the terminal.
    func statusLines() -> [String]
}

/// Owns the active node and switches roles.
@MainActor
@Observable
final class NodeRunner {
    let settings: SettingsStore
    private(set) var role: NodeRole?
    @ObservationIgnored private let music = MusicController()
    @ObservationIgnored private var node: Node?
    @ObservationIgnored private var error: String?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// `webRoot` defaults to the app's bundled `Resources/web`, else `web/dist` in the working directory (development).
    func start(role: NodeRole, source: LeaderSource.Kind = .systemTap, leaderHost: String? = nil, webRoot: String? = nil) throws {
        stop()
        error = nil
        let node: Node = switch role {
        case .leader: LeaderNode(settings: settings, music: music, webRoot: webRoot ?? Self.defaultWebRoot, source: source)
        case .follower: FollowerNode(leaderHost: leaderHost ?? settings.leaderHost)
        }
        do {
            try node.start()
        } catch {
            node.stop()
            self.error = "\(error)"
            throw error
        }
        self.node = node
        self.role = role
    }

    func stop() {
        node?.stop()
        node = nil
        role = nil
    }

    func calibrate() {
        guard let leader = node as? LeaderNode else { return }
        Task.detached { await leader.calibrateSync() }
    }

    func statusLines() -> [String] {
        node?.statusLines() ?? [error.map { "Error: \($0)" } ?? "Stopped"]
    }

    private static var defaultWebRoot: String {
        if let bundled = Bundle.main.resourcePath.map({ $0 + "/web" }),
           FileManager.default.fileExists(atPath: bundled + "/index.html") { return bundled }
        return FileManager.default.currentDirectoryPath + "/web/dist"
    }
}
