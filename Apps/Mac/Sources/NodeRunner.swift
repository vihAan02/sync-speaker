import Foundation
import MusicControl
import Observation
import SyncProtocol

/// Owns the active node and switches roles.
@MainActor
@Observable
final class NodeRunner {
    let settings: SettingsStore
    private let music: MusicController
    private(set) var role: NodeRole?
    private(set) var error: String?
    @ObservationIgnored private var leader: LeaderNode?
    @ObservationIgnored private var follower: FollowerNode?

    init(settings: SettingsStore, music: MusicController) {
        self.settings = settings
        self.music = music
    }

    func start(role: NodeRole, source: LeaderSource.Kind = .systemTap, leaderHost: String? = nil, webRoot: String) throws {
        stop()
        error = nil
        do {
            switch role {
            case .leader:
                let node = LeaderNode(settings: settings, music: music, webRoot: webRoot, sourceKind: source)
                leader = node // before starting, so that `stop` cleans up after a failed start
                try node.start()
            case .follower:
                let node = FollowerNode(settings: settings, leaderHost: leaderHost)
                follower = node
                try node.start()
            }
            self.role = role
        } catch {
            self.error = "\(error)"
            stop()
            throw error
        }
    }

    func stop() {
        leader?.stop()
        follower?.stop()
        leader = nil
        follower = nil
        role = nil
    }

    func calibrate() {
        guard let leader else { return }
        Task.detached { await leader.calibrateSync() }
    }

    /// Joins only this leader from now on; nil goes back to finding one.
    func follow(_ leader: LeaderIdentity?) {
        settings.savedLeader = leader
        restartFollower()
    }

    /// Connects to this address instead of finding the leader over Bonjour; nil goes back to that.
    func setLeaderHost(_ host: String?) {
        guard host != settings.leaderHost else { return }
        settings.leaderHost = host
        restartFollower()
    }

    private func restartFollower() {
        guard role == .follower else { return }
        try? start(role: .follower, leaderHost: settings.leaderHost, webRoot: "")
    }

    /// Leaders in range that the follower won't join unless the user picks one.
    var leaderChoices: [LeaderIdentity] {
        switch follower?.linkState {
        case .searching(_, let others): others
        case .choosing(let leaders): leaders
        default: []
        }
    }

    /// Menu/terminal status lines.
    func statusLines() -> [String] {
        if let leader {
            let s = leader.audio.engine.stats()
            var lines = [String(format: "Output: %@ · buffer %.0f ms · peak %.0f dB", leader.audio.output.deviceName, s.bufferMs, s.peakDb)]
            do {
                let ui = leader.uiState()
                lines.append(ui.capture.active
                    ? String(format: "Capture: %.0f Hz · level %.0f dB", ui.capture.sampleRate, ui.capture.levelDb)
                    : "Capture: off\(ui.capture.error.map { " (\($0))" } ?? "")")
                if let problem = leader.networkProblem { lines.append("Network: \(problem)") }
                if let b = ui.nodes.first(where: { $0.speaker == .b }) {
                    lines.append(b.playout.locked
                        ? String(format: "Follower %@: sync err %.2f ms · clock jitter %.2f ms · underruns %d",
                                 b.name, b.playout.errorMs, b.clock.jitterMs, b.playout.underruns)
                        : "Follower \(b.name): connected, not in sync yet")
                } else {
                    lines.append("Follower: not connected")
                }
                if let msg = ui.calibration.message { lines.append("Calibration: \(ui.calibration.status) — \(msg)") }
            }
            return lines
        }
        if let follower {
            let status = follower.status
            let link: String = switch follower.linkState {
            case .searching(let saved, _): "searching for \(saved?.name ?? "leader")…"
            case .choosing(let leaders): "several leaders nearby, choose one: \(leaders.map(\.name).joined(separator: ", "))"
            case .connecting(let name): "connecting to \(name)…"
            case .connected(let name): "connected to \(name)"
            }
            return [
                "Link: \(link)",
                follower.isClockSynced
                    ? String(format: "Clock: offset %.3f ms · jitter %.3f ms · rtt %.1f ms · %.1f ppm",
                             status.clock.offsetMs, status.clock.jitterMs, status.clock.rttMs, status.clock.skewPpm)
                    : "Clock: waiting for the leader's clock",
                String(format: "Playout: %@ · err %.3f ms · %.0f ppm · buffer %.0f ms · underruns %d",
                       status.playout.locked ? "locked" : "waiting", status.playout.errorMs, status.playout.ratioPpm,
                       status.playout.bufferMs, status.playout.underruns),
            ]
        }
        return [error.map { "Error: \($0)" } ?? "Stopped"]
    }

    func summaryLine() -> String {
        statusLines().joined(separator: " | ")
    }
}
