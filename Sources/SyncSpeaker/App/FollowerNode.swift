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
    private let clock = ClockClient()
    private let linkState = Mutex((text: LinkClient.searching, connected: false, targets: [OutputPlan]()))
    private let clockState = Mutex((map: ClockMap?.none, stats: ClockStats()))
    private var timer: DispatchSourceTimer?

    init(hello: NodeHello, outputs: any SpeakerOutputs, leaderHost: String?) {
        self.outputs = outputs
        link = LinkClient(hello: hello, fixedHost: leaderHost)
    }

    func start() {
        clock.onUpdate = { [weak self] map, stats in
            self?.outputs.setClockMap(map)
            self?.clockState.withLock { $0 = (map, stats) }
        }
        link.onLeader = { [weak self] leader in
            self?.linkState.withLock { ($0.connected, $0.targets) = (leader != nil, []) }
            if let leader { self?.clock.start(leader) } else { self?.clock.stop() }
        }
        link.onStatus = { [weak self] status in self?.linkState.withLock { $0.text = status } }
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
        clock.stop()
        outputs.stop()
    }

    /// How the connection to the leader stands.
    var linkStatus: (text: String, connected: Bool) { linkState.withLock { ($0.text, $0.connected) } }
    var targets: Set<ScreenTarget> {
        let plans = linkState.withLock { $0.targets }
        guard !plans.isEmpty else { return [] }
        let statuses = outputs.statuses
        return Set(plans.compactMap { plan in
            plan.letter.map { ScreenTarget($0, on: statuses.first { $0.output == plan.output }?.device) }
        })
    }

    private var status: NodeStatus {
        NodeStatus(clock: clockState.withLock { $0.stats }, outputs: outputs.statuses, devices: outputs.devices)
    }

    func statusLines() -> [String] {
        let status = status
        let clock = status.clock
        return [
            "Link: \(linkStatus.text)",
            String(format: "Clock: offset %.3f ms · jitter %.3f ms · rtt %.1f ms · %.1f ppm",
                   clock.offsetMs, clock.jitterMs, clock.rttMs, clock.skewPpm),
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
            Task {
                let map = clockState.withLock { $0.map }
                link.send(.heard(await outputs.listen(command) { map?.toLocal($0) ?? $0 }))
            }
        case .hello, .status, .heard:
            break
        }
    }
}
