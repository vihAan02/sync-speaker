import Foundation
import Observation

/// Owns the active node and switches roles.
@MainActor
@Observable
final class NodeRunner {
    let settings: SettingsStore
    private(set) var role: NodeRole?
    @ObservationIgnored private let music = MusicController()
    @ObservationIgnored private var node: Node?
    @ObservationIgnored private var error: String?
    @ObservationIgnored private let mapScreens = MapScreens()

    init(settings: SettingsStore) {
        self.settings = settings
        Task { [weak self] in
            while let self {
                mapScreens.show(node?.targets ?? [])
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// `webRoot` defaults to the app's bundled `Resources/web`, else `web/dist` in the working directory (development).
    /// `source` defaults to the one picked in the remote.
    func start(role: NodeRole, source: LeaderSource.Kind? = nil, leaderHost: String? = nil, webRoot: String? = nil) throws {
        stop()
        error = nil
        let node: Node = switch role {
        case .leader: LeaderNode(settings: settings, music: music, webRoot: webRoot ?? Self.defaultWebRoot,
                                    source: source ?? settings.soundInput.map { .input($0) } ?? .systemTap)
        case .follower: FollowerNode(hello: NodeHello(nodeID: settings.nodeID, name: HostNames.computerName, kind: .mac),
                                     outputs: OutputBank(), leaderHost: leaderHost ?? settings.leaderHost,
                                     savedLeader: settings.savedLeader) { [settings] in settings.savedLeader = $0 }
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

    /// Follows only this leader from now on; nil goes back to finding one.
    func follow(_ leader: LeaderIdentity?) {
        settings.savedLeader = leader
        restartFollower()
    }

    /// Follows the leader at this address instead of finding one; nil goes back to that.
    func follow(host: String?) {
        guard host != settings.leaderHost else { return }
        settings.leaderHost = host
        restartFollower()
    }

    private func restartFollower() {
        if role == .follower { try? start(role: .follower) }
    }

    /// Leaders nearby that the user can pick from.
    var leaderChoices: [LeaderIdentity] {
        (node as? FollowerNode)?.leaderChoices ?? []
    }

    func calibrate() {
        guard let leader = node as? LeaderNode else { return }
        Task.detached { await leader.calibrateSync() }
    }

    func toggleMapMode() {
        (node as? LeaderNode)?.toggleMapMode()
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
