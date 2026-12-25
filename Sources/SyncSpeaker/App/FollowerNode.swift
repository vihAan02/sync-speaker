import Foundation
import Synchronization

/// This device's part: `LeaderNode` or `FollowerNode`.
protocol Node: AnyObject, Sendable {
    func start() throws
    func stop()
    /// Status for the menu and the terminal.
    func statusLines() -> [String]
    /// The map mode targets this device should show.
    var targets: Set<ScreenTarget> { get }
}

/// A speaker's map mode target, and the screen it belongs on.
struct ScreenTarget: Hashable {
    var speaker: SpeakerID
    /// The TV or display with this name; nil for the device's own screen.
    var display: String?

    init(_ speaker: SpeakerID, on device: OutputDevice?) {
        self.speaker = speaker
        display = device?.kind == .tv ? device?.name : nil
    }
}

/// A device that joins a leader: follows its clock and plays what it asks for. Runs on Macs and in the iPhone app.
final class FollowerNode: Node, @unchecked Sendable {
    private let outputs: any SpeakerOutputs
    private let link: LinkClient
    private let clockClient = ClockClient()
    private let linkState: Mutex<(state: LinkClient.State, connected: Bool, targets: [OutputPlan])>
    private let clockState = Mutex((map: ClockMap?.none, stats: ClockStats(), updatedNs: Int64(0)))
    private var timer: DispatchSourceTimer?

    /// Without a new clock map for this long, the clock no longer counts as synced. There is normally one every 1.6 s.
    private static let staleClockNs: Int64 = 10_000_000_000

    /// - Parameters:
    ///   - leaderHost: joins the leader at this address instead of finding one nearby.
    ///   - savedLeader: the only leader to join. If nil, joins the one nearby, or waits for a choice if there are several.
    ///   - onPaired: called with the leader to save.
    init(hello: NodeHello, outputs: any SpeakerOutputs, leaderHost: String?, savedLeader: LeaderIdentity?,
         onPaired: @escaping @Sendable (LeaderIdentity) -> Void) {
        self.outputs = outputs
        link = LinkClient(hello: hello, fixedHost: leaderHost, savedLeader: savedLeader)
        link.onPaired = onPaired
        linkState = Mutex((.searching(savedLeader), false, []))
    }

    func start() {
        clockClient.onUpdate = { [weak self] map, stats in
            self?.outputs.setClockMap(map)
            self?.clockState.withLock { $0 = (map, stats, HostClock.nowNs()) }
        }
        link.onLeader = { [weak self] leader in
            self?.linkState.withLock {
                $0.connected = leader != nil
                if leader?.isHandover != true { $0.targets = [] }
            }
            if let leader { self?.clockClient.start(leader) } else { self?.clockClient.stop() }
        }
        link.onStateChange = { [weak self] state in self?.linkState.withLock { $0.state = state } }
        link.onAudio = { [weak self] chunk in
            guard let (header, samples) = AudioChunkHeader.decode(chunk) else { return }
            samples.withUnsafeBufferPointer { self?.outputs.ingest(header, $0) }
        }
        link.onControl = { [weak self] in self?.handle($0) }
        link.start()
        timer = repeatingTimer(every: 0.5) { [weak self] in self.map { $0.link.send(.status($0.status)) } }
    }

    func stop() {
        timer?.cancel()
        link.stop()
        clockClient.stop()
        outputs.stop()
    }

    /// How the connection to the leader stands.
    var linkStatus: (text: String, connected: Bool) { linkState.withLock { ($0.state.text, $0.connected) } }
    /// Leaders nearby that it won't join unless the user picks one.
    var leaderChoices: [LeaderIdentity] {
        switch linkState.withLock({ $0.state }) {
        case .searching(_, let others): others
        case .choosing(let leaders): leaders
        case .connecting, .connected: []
        }
    }
    var targets: Set<ScreenTarget> {
        let plans = linkState.withLock { $0.targets }
        guard !plans.isEmpty else { return [] }
        let statuses = outputs.statuses
        return Set(plans.compactMap { plan in
            plan.letter.map { ScreenTarget($0, on: statuses.first { $0.output == plan.output }?.device) }
        })
    }

    var status: NodeStatus {
        let clock = clock
        var status = NodeStatus(clock: clock?.stats ?? ClockStats(), outputs: outputs.statuses, devices: outputs.devices)
        // An output only knows how well it follows its clock map, not whether that map is still right.
        if clock == nil { for i in status.outputs.indices { status.outputs[i].playout.locked = false } }
        return status
    }

    /// Nil without a clock map, or with one that is too old to rely on.
    private var clock: (map: ClockMap, stats: ClockStats)? {
        let (map, stats, updatedNs) = clockState.withLock { $0 }
        guard let map, HostClock.nowNs() - updatedNs < Self.staleClockNs else { return nil }
        return (map, stats)
    }

    func statusLines() -> [String] {
        let status = status
        let clock = status.clock
        return [
            "Link: \(linkStatus.text)",
            clock.samples > 0
                ? String(format: "Clock: offset %.3f ms · jitter %.3f ms · rtt %.1f ms · %.1f ppm",
                         clock.offsetMs, clock.jitterMs, clock.rttMs, clock.skewPpm)
                : "Clock: waiting for the leader's clock",
        ] + status.outputs.map { output in
            let playout = output.playout
            return String(format: "%@: %@ · err %.3f ms · %.0f ppm · buffer %.0f ms · underruns %d", output.device?.name ?? "Not connected",
                          playout.locked ? "locked" : "waiting", playout.errorMs, playout.ratioPpm, playout.bufferMs, playout.underruns)
        }
    }

    private func handle(_ message: ControlMessage) {
        switch message {
        case .play(let plans):
            outputs.apply(plans)
            linkState.withLock { $0.targets = plans.filter { $0.mapMode == true } }
        case .chirp(let chirp):
            outputs.play(chirp)
        case .listen(let command):
            // With a clock that is off, it would listen at the wrong moment.
            guard let (map, stats) = clock, stats.isSettled else {
                return link.send(.heard(ChirpReport(id: command.id, error: "not in step with the leader yet")))
            }
            Task { link.send(.heard(await outputs.listen(command) { map.toLocal($0) })) }
        case .hello, .status, .heard:
            break
        }
    }
}
