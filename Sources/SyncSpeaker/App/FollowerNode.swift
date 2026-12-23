import Foundation
import Synchronization

/// Speaker B: follows the leader's clock, plays the stream with the leader's render plan.
final class FollowerNode: Node, @unchecked Sendable {
    private let output = AudioOutput()
    private let hello = NodeHello(nodeID: UUID().uuidString, name: HostNames.computerName, role: .follower)
    private let link: LinkClient
    private let clock = ClockClient()
    private let linkStatus = Mutex(LinkClient.searching)
    private let clockState = Mutex((map: ClockMap?.none, stats: ClockStats()))
    private var timers: [DispatchSourceTimer] = []

    init(leaderHost: String?) {
        link = LinkClient(hello: hello, fixedHost: leaderHost)
    }

    func start() throws {
        try output.start()
        let engine = output.engine

        clock.onUpdate = { [weak self] map, stats in
            engine.setClockMap(map)
            self?.clockState.withLock { $0 = (map, stats) }
        }
        link.onLeader = { [weak self] leader in
            if let leader { self?.clock.start(leader) } else { self?.clock.stop() }
        }
        link.onStatus = { [weak self] status in self?.linkStatus.withLock { $0 = status } }
        link.onAudio = { engine.ingest(chunk: $0) }
        link.onControl = { [weak self] in self?.handle($0) }
        link.start()

        timers = [
            repeatingTimer(every: 0.5) { [weak self] in self.map { $0.link.send(.status($0.status)) } },
            repeatingTimer(every: 2) { [weak self] in self?.output.restartIfDeviceChanged() },
        ]
    }

    func stop() {
        timers.forEach { $0.cancel() }
        link.stop()
        clock.stop()
        output.stop()
    }

    private var status: NodeStatus {
        NodeStatus(nodeID: hello.nodeID, name: hello.name, role: .follower, clock: clockState.withLock { $0.stats },
                   playout: output.engine.stats())
    }

    func statusLines() -> [String] {
        let (clock, playout) = (status.clock, status.playout)
        return [
            "Link: \(linkStatus.withLock { $0 })",
            String(format: "Clock: offset %.3f ms · jitter %.3f ms · rtt %.1f ms · %.1f ppm",
                   clock.offsetMs, clock.jitterMs, clock.rttMs, clock.skewPpm),
            String(format: "Playout: %@ · err %.3f ms · %.0f ppm · buffer %.0f ms · underruns %d",
                   playout.locked ? "locked" : "waiting", playout.errorMs, playout.ratioPpm, playout.bufferMs, playout.underruns),
        ]
    }

    private func handle(_ message: ControlMessage) {
        switch message {
        case .renderPlan(let render):
            output.engine.setRender(render)
        case .settings(let settings):
            output.engine.setMaster(settings.masterVolume)
            output.engine.setTrim(seconds: settings.trimSeconds)
        case .calibrate(let command):
            Task {
                let map = clockState.withLock { $0.map }
                let report = await Calibration.perform(command, as: .b, output: output) { map?.toLocal($0) ?? $0 }
                link.send(.calibrationResult(report))
            }
        case .hello, .status, .calibrationResult:
            break
        }
    }
}
