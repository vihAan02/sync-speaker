import CoreAudio
import Foundation

/// The leader Mac: captures audio, owns the cluster clock, serves the web UI, and tells every speaker what to play.
final class LeaderNode: Node, @unchecked Sendable {
    /// One output of one connected device.
    struct Member {
        var host: any SpeakerHost
        var output: String
        var settings: SpeakerSettings
        var status: OutputStatus?
        /// The device behind the output. Nil while it is unplugged.
        var device: OutputDevice? { status?.device }
        var kind: SpeakerKind { device?.kind ?? settings.device?.kind ?? host.kind }
    }

    let settings: SettingsStore
    let local = LocalHost()
    private let music: MusicController
    private let webRoot: String
    private let link = LinkServer()
    private let clock = ClockServer()
    private let source: LeaderSource
    private var timers: [DispatchSourceTimer] = []
    private var tasks: [Task<Void, Never>] = []

    /// Guards everything below.
    let lock = NSLock()
    var calibration = UIState.Calibration()
    var calibrating = false
    private var roster: SpeakerRoster
    private var browsers: [String: BrowserHost] = [:]
    private var members: [Member] = []
    private var outdated: [String] = []
    /// What each device was last told to play.
    private var sent: [ObjectIdentifier: [OutputPlan]] = [:]
    private var planner = RenderPlanner()
    private var plan = RenderPlan()
    private var renders: [SpeakerID: SpeakerRender] = [:]
    private var latencyMs: Double
    private var anchors: [SpeakerID: [Double]]
    private var pose: ListenerPose?
    private var poseReceivedNs: Int64 = 0
    private var phoneLocked = false
    /// How many iPhones have the app open.
    private var phones = 0
    private var mapMode = false
    /// The setting `latencyMs` was worked out from.
    private var followedSetting = 0.0
    private var musicState = UIState.Music()
    private var inputs: [UIState.SoundInput] = []
    private var serverError: String?
    private var linkProblem: String?
    private var clockProblem: String?
    /// Where other devices reach the web server, best address first.
    private var addresses: [String] = []
    /// This Mac's number on the network when `addresses` was worked out.
    private var ownNumber: String?

    init(settings: SettingsStore, music: MusicController, webRoot: String, source: LeaderSource.Kind) {
        self.settings = settings
        self.music = music
        self.webRoot = webRoot
        anchors = settings.anchors
        latencyMs = source.input == nil ? settings.playoutLatencyMs : settings.inputLatencyMs
        roster = SpeakerRoster(known: settings.speakers, legacyTrim: settings.takeLegacyFollowerTrim())
        self.source = LeaderSource(kind: source, outputs: local.outputs, latencyMs: latencyMs)
    }

    func start() throws {
        findInputs()
        findAddresses()
        update()
        local.outputs.settle() // open the output first so our process is excluded from the tap
        clock.onProblem = { [weak self] problem in self?.lock.withLock { self?.clockProblem = problem } }
        try clock.start()
        link.onProblem = { [weak self] problem in self?.lock.withLock { self?.linkProblem = problem } }
        try link.start(serviceName: local.name, nodeID: settings.nodeID, hostName: HostNames.localHostName)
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
            repeatingTimer(every: 0.05) { [weak self] in self?.update() },
            repeatingTimer(every: 2) { [weak self] in
                self?.source.restartIfNeeded()
                self?.findInputs()
                self?.findAddresses()
            },
        ]
    }

    func stop() {
        timers.forEach { $0.cancel() }
        tasks.forEach { $0.cancel() }
        source.stop()
        link.stop()
        clock.stop()
        local.outputs.stop()
    }

    func statusLines() -> [String] {
        let state = uiState()
        let name = state.input?.name ?? "Capture"
        var lines = [state.capture.active
            ? name + String(format: ": %.0f Hz, %d channels · level %.0f dB", state.capture.sampleRate, state.capture.channels,
                            state.capture.levelDb)
            : "\(name): off\(state.capture.error.map { " (\($0))" } ?? "")"]
        lines += state.speakers.map { speaker in
            let playing = speaker.playout.locked ? String(format: "sync err %.2f ms", speaker.playout.errorMs) : "waiting"
            return "\(speaker.id.rawValue) \(speaker.name)\(speaker.device.map { " (\($0))" } ?? ""): \(speaker.target.role.shortName) · "
                + (speaker.connected ? "\(playing) · underruns \(speaker.playout.underruns)" : "not connected")
        }
        if let problem = lock.withLock({ networkProblem }) { lines.append("Network: \(problem)") }
        lines += state.outdated.map { "\($0) needs the same SyncSpeaker version as this Mac" }
        if let message = state.calibration.message { lines.append("Calibration: \(state.calibration.status) — \(message)") }
        return lines
    }

    /// Why other devices can't reach this leader, if they can't. Call with `lock` held.
    private var networkProblem: String? { linkProblem ?? clockProblem }

    private func findInputs() {
        let found = AudioObjectID.inputs().map(\.input)
        lock.withLock { inputs = found }
    }

    /// Wi-Fi may come up after the app, and the number changes with the network.
    private func findAddresses() {
        let number = HostNames.localIPv4
        guard lock.withLock({ addresses.isEmpty || number != ownNumber }) else { return }
        // TVs and older phones can't look up ".local" names, so the number comes first.
        let found = [HostNames.localIPv4, HostNames.localHostName].compactMap { $0 }
            .map { "http://\($0):\(SyncConstants.httpPort)" }
        lock.withLock { (addresses, ownNumber) = (found, number) }
    }

    /// How long after capture the sound should be heard. A sound input has its own setting.
    private var latencySetting: Double {
        get { source.input == nil ? settings.playoutLatencyMs : settings.inputLatencyMs }
        set { if source.input == nil { settings.playoutLatencyMs = newValue } else { settings.inputLatencyMs = newValue } }
    }

    // MARK: Speakers

    /// Works out what every connected speaker should play and tells the ones where that changed. Runs 20 times a second.
    private func update() {
        let channels = source.state.channels
        let followers = link.followers
        let changes = lock.withLock { () -> [(any SpeakerHost, [OutputPlan])] in
            let current = followers.filter { $0.hello.version == SyncConstants.linkVersion }
            outdated = followers.filter { $0.hello.version != SyncConstants.linkVersion }.map(\.name).sorted()
            let hosts: [any SpeakerHost] = [local] + current + Array(browsers.values)
            let known = roster.known
            roster.connected = Set(hosts.map(\.id))
            members = hosts.flatMap { host in
                let status = host.status
                return roster.outputs(of: host.id).map { output, settings in
                    Member(host: host, output: output, settings: settings, status: status?.outputs.first { $0.output == output })
                }
            }.sorted { $0.settings.id < $1.settings.id }
            if roster.known != known { settings.speakers = roster.known }

            arrange(channels: channels)
            raiseLatencyIfNeeded()

            var changes: [(any SpeakerHost, [OutputPlan])] = []
            for host in hosts {
                let plans = members.filter { $0.host === host }.map { member in
                    OutputPlan(output: member.output, letter: member.settings.id, deviceUID: member.settings.device?.uid,
                               render: renders[member.settings.id] ?? SpeakerRender(),
                               volume: calibrating || !isPresent(member) ? 0 : settings.masterVolume * member.settings.level,
                               trimSeconds: member.settings.trimSeconds,
                               mapMode: mapMode && member.kind.hasScreen ? true : nil)
                }
                if sent[ObjectIdentifier(host)] != plans { changes.append((host, plans)) }
                sent[ObjectIdentifier(host)] = plans
            }
            let present = Set(hosts.map { ObjectIdentifier($0) })
            sent = sent.filter { present.contains($0.key) }

            // Each remote device only gets the channels its speakers use.
            source.routes = hosts.dropFirst().compactMap { host in
                let mask = channels == 2 ? 0b11
                    : SurroundMix.channelMask(members.filter { $0.host === host }.compactMap { renders[$0.settings.id] })
                return (mask, host)
            }
            source.latencyMs = latencyMs
            return changes
        }
        for (host, plans) in changes { host.play(plans) }
    }

    /// Added outputs count only while their device is there. A main output is given a moment to open.
    private func isPresent(_ member: Member) -> Bool {
        member.device != nil || (member.output == OutputPlan.main && member.status == nil)
    }

    /// Gives every speaker its role, delay and mix.
    private func arrange(channels: Int) {
        let following = settings.spatialMode == .sweetSpot
        let speakers = members.filter(isPresent).map { member in
            RenderPlanner.Speaker(id: member.settings.id, kind: member.kind, role: member.settings.role,
                                  position: anchor(member.settings.id))
        }
        plan = planner.plan(
            speakers: speakers,
            phone: following ? pose.map { Vec2(x: $0.position[0], z: $0.position[2]) } : nil,
            forward: pose?.forward.flatMap { $0.count == 2 ? Vec2(x: $0[0], z: $0[1]) : nil },
            locked: phoneLocked, time: Double(HostClock.nowNs()) / 1e9)
        let roles = Set(plan.targets.values.map(\.role))
        renders = Dictionary(uniqueKeysWithValues: speakers.compactMap { speaker in
            guard let target = plan.targets[speaker.id],
                  let member = members.first(where: { $0.settings.id == speaker.id }) else { return nil }
            var render = SurroundMix.render(target.role, among: roles, channels: channels, band: member.settings.band)
            render.delaySeconds += target.delaySeconds
            render.gain = target.gain
            return (speaker.id, render)
        })
    }

    /// Audio has to be on its way before a slow output (a TV, Bluetooth, AirPlay) needs it, so the shared delay follows
    /// the slowest speaker when that needs more than the setting.
    private func raiseLatencyIfNeeded() {
        let needed = members.filter { $0.device != nil }.map { member in
            (member.status?.playout.outputLatencyMs ?? 0) + member.settings.trimSeconds * 1000 + member.host.bufferMs
        }.max() ?? 0
        let setting = latencySetting, target = max(setting, (needed / 10).rounded(.up) * 10)
        // Changing it makes every speaker skip, so don't chase small changes downwards, unless the setting changed.
        if target > latencyMs || target < latencyMs - 30 || target == setting || setting != followedSetting {
            latencyMs = min(target, SyncConstants.playoutLatencyRangeMs.upperBound)
        }
        followedSetting = setting
    }

    /// Where the iPhone app placed a speaker, in the horizontal plane.
    func anchor(_ id: SpeakerID) -> Vec2? {
        anchors[id].flatMap { $0.count == 3 ? Vec2(x: $0[0], z: $0[2]) : nil }
    }

    /// The speakers that can play right now, in letter order.
    var presentMembers: [Member] {
        lock.withLock { members.filter { $0.device != nil } }
    }

    /// Adds to the current value: the one in `members` can be an update behind.
    func addTrim(_ seconds: Double, to id: SpeakerID) {
        change { $0.update(id) { $0.trimSeconds += seconds } }
    }

    private func change(_ body: (inout SpeakerRoster) -> Void) {
        lock.withLock {
            body(&roster)
            settings.speakers = roster.known
        }
    }

    func add(_ browser: BrowserHost) {
        lock.withLock { browsers[browser.id] = browser }
    }

    func remove(_ browser: BrowserHost) {
        lock.withLock { if browsers[browser.id] === browser { browsers[browser.id] = nil } }
    }

    // MARK: Clients

    func uiState() -> UIState {
        var capture = source.state
        return lock.withLock {
            let speakers = members.map { member in
                let playout = member.status?.playout ?? PlayoutStats()
                return UIState.Speaker(
                    id: member.settings.id, name: member.host.name, device: member.device?.name ?? member.settings.device?.name,
                    kind: member.kind, connected: isPresent(member), removable: member.output != OutputPlan.main,
                    chosenRole: member.settings.role, band: member.settings.band, level: member.settings.level,
                    trimMs: member.settings.trimSeconds * 1000, clock: member.host.status?.clock ?? ClockStats(), playout: playout,
                    target: renders[member.settings.id] ?? SpeakerRender())
            }
            let available = Dictionary(grouping: members) { $0.host.id }.values.flatMap { outputs -> [UIState.AvailableOutput] in
                let host = outputs[0].host
                let used = Set(outputs.flatMap { [$0.device?.uid, $0.settings.device?.uid] })
                return (host.status?.devices ?? []).filter { !used.contains($0.uid) }
                    .map { UIState.AvailableOutput(host: host.id, hostName: host.name, device: $0) }
            }.sorted { ($0.hostName, $0.device.name) < ($1.hostName, $1.device.name) }
            let shown = members.filter(isPresent).map(\.settings.id)
            let anchored = shown.count > 1 && shown.allSatisfy { anchor($0) != nil }
            let positions = shown.map { id in
                (id, (anchored ? anchor(id) : nil) ?? RenderPlanner.assumedPosition(
                    of: renders[id]?.role ?? .stereo, spacing: settings.baselineMeters ?? 1.5))
            }
            let room = UIState.Room(
                speakers: Dictionary(uniqueKeysWithValues: positions),
                listener: pose.map { Vec2(x: $0.position[0], z: $0.position[2]) },
                head: plan.head,
                forward: plan.facing,
                locked: phoneLocked,
                tracking: phones > 0 ? (pose?.tracking.rawValue ?? "waiting") : "disconnected",
                poseAgeMs: pose == nil ? nil : Double(HostClock.nowNs() - poseReceivedNs) / 1e6,
                anchored: anchored)
            capture.error = capture.error ?? networkProblem ?? serverError
            return UIState(
                leaderName: local.name, addresses: addresses, speakers: speakers, availableOutputs: available, outdated: outdated,
                room: room, spatialMode: settings.spatialMode, mapMode: mapMode, playoutLatencyMs: latencySetting,
                effectiveLatencyMs: latencyMs, masterVolume: settings.masterVolume, music: musicState, capture: capture,
                input: source.input, inputs: inputs, calibration: calibration)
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
                let range = SyncConstants.playoutLatencyRangeMs
                if let ms = command.value { latencySetting = min(range.upperBound, max(range.lowerBound, ms)) }
            case "soundInput":
                let input = lock.withLock { inputs.first { $0.uid == command.device } }
                guard input != nil || command.device == nil else { return .error("That input isn't connected anymore") }
                settings.soundInput = input
                source.change(to: input.map { .input($0) } ?? .systemTap)
            case "mapMode":
                if let value = command.value { lock.withLock { mapMode = value > 0 } }
            case "masterVolume":
                if let volume = command.value { settings.masterVolume = min(1, max(0, volume)) }
            case "calibrateSync":
                Task { await calibrateSync() }
            case "speakerRole", "speakerBand", "speakerLevel", "speakerTrim", "removeSpeaker", "identify", "addOutput":
                return handle(speakerCommand: command)
            default:
                return .error("Unknown command \(command.cmd)")
            }
        } catch {
            return .error("\(error)")
        }
        return nil
    }

    private func handle(speakerCommand command: UICommand) -> UIReply? {
        if command.cmd == "addOutput" {
            let main = lock.withLock { members.first { $0.host.id == command.host && $0.output == OutputPlan.main } }
            guard let main, let device = main.host.status?.devices.first(where: { $0.uid == command.device }) else {
                return .error("That output isn't connected anymore")
            }
            change { $0.addOutput(device, to: main.host.id, mainDevice: main.device) }
            return nil
        }
        guard let id = command.speaker, let member = lock.withLock({ members.first { $0.settings.id == id } }) else {
            return .error("That speaker isn't connected anymore")
        }
        switch command.cmd {
        case "speakerRole":
            change { $0.update(id) { $0.role = command.text.flatMap(SpeakerRole.init(rawValue:)) } }
        case "speakerBand":
            guard let band = command.band, band.count == 2, band[0] >= 20, band[1] <= 20_000, band[0] < band[1] else { break }
            change { $0.update(id) { $0.band = band } }
        case "speakerLevel":
            if let level = command.value { change { $0.update(id) { $0.level = min(1, max(0, level)) } } }
        case "speakerTrim":
            if let ms = command.value { change { $0.update(id) { $0.trimSeconds = min(2_500, max(-500, ms)) / 1000 } } }
        case "removeSpeaker":
            change { $0.removeOutput(id) }
        default: // identify
            member.host.play(ChirpCommand(output: member.output, up: true, startClusterNs: HostClock.nowNs() + Int64((latencyMs + 200) * 1e6)))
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
            case .mapMode(let on):
                mapMode = on
            }
        }
    }

    func setPhoneConnected(_ connected: Bool) {
        lock.withLock {
            phones += connected ? 1 : -1
            // Nobody is left to end it.
            if phones == 0 { mapMode = false }
        }
    }

    var targets: Set<ScreenTarget> {
        lock.withLock {
            guard mapMode else { return [] }
            return Set(members.filter { $0.host === local && $0.kind.hasScreen }.map { ScreenTarget($0.settings.id, on: $0.device) })
        }
    }

    func toggleMapMode() {
        lock.withLock { mapMode.toggle() }
    }
}
