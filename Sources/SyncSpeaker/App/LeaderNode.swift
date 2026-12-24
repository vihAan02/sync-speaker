import Foundation

/// Speaker A: captures audio, owns the cluster clock, serves the web UI, plans spatial rendering.
final class LeaderNode: Node, @unchecked Sendable {
    private let output = AudioOutput()
    private let settings: SettingsStore
    private let music: MusicController
    private let webRoot: String
    private let name = HostNames.computerName
    private let link = LinkServer()
    private let clock = ClockServer()
    private let source: LeaderSource
    private var timers: [DispatchSourceTimer] = []
    private var tasks: [Task<Void, Never>] = []

    /// Guards everything below.
    private let lock = NSLock()
    private var planner = RenderPlanner()
    private var anchors: [SpeakerID: [Double]]
    private var pose: ListenerPose?
    private var poseReceivedNs: Int64 = 0
    private var phoneLocked = false
    private var phoneConnected = false
    private var plan: RenderPlan?
    /// What A and B are asked to play.
    private var targets = [SpeakerRender(channel: .left), SpeakerRender(channel: .right)]
    private var follower: (peer: UUID, status: NodeStatus?)?
    private var calibrating = false
    private var calibration = UIState.Calibration()
    private var pendingReport: (id: UInt64, continuation: CheckedContinuation<CalibrationReport?, Never>)?
    private var musicState = UIState.Music()
    private var serverError: String?

    init(settings: SettingsStore, music: MusicController, webRoot: String, source: LeaderSource.Kind) {
        self.settings = settings
        self.music = music
        self.webRoot = webRoot
        anchors = settings.anchors
        self.source = LeaderSource(kind: source, engine: output.engine, link: link, settings: settings)
    }

    func start() throws {
        // The leader's host clock *is* cluster time.
        output.engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        output.engine.setMaster(settings.masterVolume)
        try output.start() // start output first so our process is excluded from the tap
        try clock.start()
        link.onControl = { [weak self] peer, message in self?.handle(message, from: peer) }
        link.onPeersChanged = { [weak self] in self?.refreshFollower() }
        try link.start(serviceName: name, hostName: HostNames.localHostName)
        do {
            try source.start()
        } catch {
            // Keep serving the UI so the problem is visible there.
            NSLog("SyncSpeaker: capture failed: \(error)")
        }

        tasks = [
            Task.detached { [weak self, webRoot] in
                do {
                    if let self { try await runControlServer(webRoot: webRoot, leader: self) }
                } catch {
                    self?.lock.withLock { self?.serverError = "\(error)" }
                    NSLog("SyncSpeaker: web server stopped: \(error)")
                }
            },
            Task { @MainActor [weak self, music] in
                while !Task.isCancelled {
                    let state = music.status()
                    self?.lock.withLock { self?.musicState = state }
                    try? await Task.sleep(for: .seconds(1))
                }
            },
        ]
        timers = [
            repeatingTimer(every: 0.05) { [weak self] in self?.updatePlan() },
            repeatingTimer(every: 2) { [weak self] in self?.output.restartIfDeviceChanged() },
        ]
    }

    func stop() {
        timers.forEach { $0.cancel() }
        tasks.forEach { $0.cancel() }
        source.stop()
        link.stop()
        clock.stop()
        output.stop()
        finishReport(nil)
    }

    func statusLines() -> [String] {
        let state = uiState()
        let playout = state.nodes[0].playout
        var lines = [
            String(format: "Output: %@ · buffer %.0f ms · peak %.0f dB", output.deviceName, playout.bufferMs, playout.peakDb),
            state.capture.active
                ? String(format: "Capture: %.0f Hz · level %.0f dB", state.capture.sampleRate, state.capture.levelDb)
                : "Capture: off\(state.capture.error.map { " (\($0))" } ?? "")",
            "Follower: not connected",
        ]
        if state.nodes.count > 1 {
            let b = state.nodes[1]
            lines[2] = String(format: "Follower %@: sync err %.2f ms · clock jitter %.2f ms · underruns %d",
                              b.name, b.playout.errorMs, b.clock.jitterMs, b.playout.underruns)
        }
        if let message = state.calibration.message { lines.append("Calibration: \(state.calibration.status) — \(message)") }
        return lines
    }

    // MARK: Spatial planning

    private func updatePlan() {
        let (renders, peer, muted) = lock.withLock {
            let mode = settings.spatialMode
            let plan = planner.plan(
                speakers: speakerPositions(),
                phone: mode == .sweetSpot ? pose.map { Vec2(x: $0.position[0], z: $0.position[2]) } : nil,
                forward: pose?.forward.flatMap { $0.count == 2 ? Vec2(x: $0[0], z: $0[1]) : nil },
                locked: phoneLocked, time: Double(HostClock.nowNs()) / 1e9)
            self.plan = plan
            targets = mode == .off ? [SpeakerRender(channel: .left), SpeakerRender(channel: .right)] : plan.speakers
            return (targets, follower?.peer, calibrating)
        }
        output.engine.setRender(renders[0])
        if let peer {
            link.send(.renderPlan(renders[1]), to: peer)
            link.send(.settings(NodeSettings(masterVolume: muted ? 0 : settings.masterVolume,
                                             trimSeconds: settings.followerTrimSeconds)), to: peer)
        }
    }

    /// Positions of A and B in the horizontal plane: ARKit anchors when set, otherwise a line along x.
    private func speakerPositions() -> [Vec2] {
        if let a = anchors[.a], let b = anchors[.b], a.count == 3, b.count == 3 {
            return [Vec2(x: a[0], z: a[2]), Vec2(x: b[0], z: b[2])]
        }
        let half = (settings.baselineMeters ?? 1.5) / 2
        return [Vec2(x: -half, z: 0), Vec2(x: half, z: 0)]
    }

    // MARK: Link

    private func refreshFollower() {
        let followers = link.followers
        lock.withLock {
            if let first = followers.first {
                if follower?.peer != first { follower = (first, nil) }
            } else {
                follower = nil
            }
        }
    }

    private func handle(_ message: ControlMessage, from peer: UUID) {
        switch message {
        case .status(let status):
            lock.withLock { if follower?.peer == peer { follower?.status = status } }
        case .calibrationResult(let report):
            finishReport(report, id: report.id)
        case .hello, .renderPlan, .settings, .calibrate:
            break
        }
    }

    // MARK: Calibration

    func calibrateSync() async {
        let peer = lock.withLock { () -> UUID? in
            guard !calibrating else { return nil }
            guard let peer = follower?.peer else {
                calibration = .init(status: "failed", message: "No follower connected")
                return nil
            }
            calibrating = true
            calibration = .init(status: "running", message: "Listening for chirps…")
            return peer
        }
        guard let peer else { return }
        let savedMaster = settings.masterVolume
        output.engine.setMaster(0) // duck music on both nodes
        let result = await runCalibration(with: peer)
        output.engine.setMaster(savedMaster)
        lock.withLock {
            calibration = result
            calibrating = false
        }
    }

    private func runCalibration(with peer: UUID) async -> UIState.Calibration {
        func failed(_ message: String) -> UIState.Calibration { .init(status: "failed", message: message) }

        try? await Task.sleep(for: .milliseconds(200))
        let command = Calibration.command(nowClusterNs: HostClock.nowNs())
        async let remote = withCheckedContinuation { continuation in
            lock.withLock { pendingReport = (command.id, continuation) }
            link.send(.calibrate(command), to: peer)
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [weak self] in self?.finishReport(nil, id: command.id) }
        }
        let a = await Calibration.perform(command, as: .a, output: output) { $0 }
        guard let b = await remote else { return failed("Follower did not report back") }
        if let error = a.error ?? b.error { return failed(error) }
        guard let aA = a.arrivals[.a], let aB = a.arrivals[.b], let bA = b.arrivals[.a], let bB = b.arrivals[.b] else {
            return failed("no chirps detected")
        }
        let (distance, bLate) = Calibration.solve(xA: aB - aA, xB: bB - bA)
        guard distance < 30, abs(bLate) < 0.2 else {
            return failed(String(format: "Implausible result (%.2f m, %.1f ms) — try a quieter room", distance, bLate * 1000))
        }
        settings.followerTrimSeconds += bLate
        settings.baselineMeters = distance
        return .init(status: "done", message: "Follower trim adjusted", baselineMeters: distance, residualMs: bLate * 1000)
    }

    /// Hands the follower's report (or nil: gave up) to the calibration waiting for it. No `id` means any.
    private func finishReport(_ report: CalibrationReport?, id: UInt64? = nil) {
        let waiting = lock.withLock { () -> CheckedContinuation<CalibrationReport?, Never>? in
            guard let pending = pendingReport, id == nil || id == pending.id else { return nil }
            pendingReport = nil
            return pending.continuation
        }
        waiting?.resume(returning: report)
    }

    // MARK: Clients

    func uiState() -> UIState {
        let playout = output.engine.stats()
        var capture = source.state
        return lock.withLock {
            let speakers = speakerPositions()
            var nodes = [UIState.Node(speaker: .a, name: name, role: .leader, clock: ClockStats(samples: 1), playout: playout,
                                      target: targets[0])]
            if let follower {
                nodes.append(UIState.Node(
                    speaker: .b, name: follower.status?.name ?? "Follower", role: .follower,
                    clock: follower.status?.clock ?? ClockStats(), playout: follower.status?.playout ?? PlayoutStats(),
                    target: targets[1]))
            }
            let room = UIState.Room(
                speakers: [.a: speakers[0], .b: speakers[1]],
                listener: pose.map { Vec2(x: $0.position[0], z: $0.position[2]) },
                head: plan?.head,
                forward: plan?.facing,
                locked: phoneLocked,
                tracking: phoneConnected ? (pose?.tracking.rawValue ?? "waiting") : "disconnected",
                poseAgeMs: pose == nil ? nil : Double(HostClock.nowNs() - poseReceivedNs) / 1e6,
                anchored: anchors[.a] != nil && anchors[.b] != nil)
            capture.error = capture.error ?? serverError
            return UIState(
                leaderName: name, nodes: nodes, room: room, spatialMode: settings.spatialMode,
                playoutLatencyMs: settings.playoutLatencyMs, masterVolume: settings.masterVolume, music: musicState,
                capture: capture, calibration: calibration)
        }
    }

    /// Runs a client's command; the optional reply goes only to the sender.
    func handle(command: UICommand) async -> UIReply? {
        do {
            switch command.cmd {
            case "music":
                if command.action == "volume", let volume = command.value {
                    try await music.setVolume(Int(volume))
                } else {
                    try await music.perform(command.action ?? "")
                }
            case "playlists":
                return .playlists(try await music.playlists())
            case "playPlaylist":
                if let name = command.text { try await music.playPlaylist(named: name) }
            case "search":
                guard let query = command.text, !query.isEmpty else { break }
                return .searchResults(query: query, tracks: try await music.searchLibrary(query))
            case "playTrack":
                if let id = command.text { try await music.playTrack(persistentID: id) }
            case "spatialMode":
                if let mode = command.text.flatMap(SpatialMode.init(rawValue:)) { settings.spatialMode = mode }
            case "playoutLatency":
                if let ms = command.value { settings.playoutLatencyMs = min(1_000, max(80, ms)) }
            case "masterVolume":
                guard let volume = command.value else { break }
                settings.masterVolume = min(1, max(0, volume))
                output.engine.setMaster(settings.masterVolume)
            case "calibrateSync":
                Task { await calibrateSync() }
            case "resetTrim":
                settings.followerTrimSeconds = 0
                lock.withLock { calibration = .init(message: "Trim reset") }
            default:
                return .error("Unknown command \(command.cmd)")
            }
        } catch {
            return .error("\(error)")
        }
        return nil
    }

    func handle(phone: PhoneMessage) {
        lock.withLock {
            switch phone {
            case .anchor(let anchor):
                anchors[anchor.speaker] = anchor.position
                settings.anchors = anchors
                planner.resetSmoothing()
            case .pose(let newPose):
                guard !phoneLocked, newPose.position.count == 3 else { return }
                pose = newPose
                poseReceivedNs = HostClock.nowNs()
            case .lock(let isLocked):
                phoneLocked = isLocked
            case .resetRoom:
                anchors = [:]
                settings.anchors = [:]
                pose = nil
                phoneLocked = false
                planner.resetSmoothing()
            case .spatialMode(let mode):
                settings.spatialMode = mode
            }
        }
    }

    func setPhoneConnected(_ connected: Bool) {
        lock.withLock { phoneConnected = connected }
    }
}
