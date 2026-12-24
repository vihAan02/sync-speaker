import Foundation
import Synchronization

/// A device with speakers, as the leader sees it: itself, a Mac or iPhone that joined, or a browser.
protocol SpeakerHost: AnyObject, Sendable {
    /// Stays the same whenever this device returns.
    var id: String { get }
    var name: String { get }
    var kind: SpeakerKind { get }
    /// How long before it is heard audio has to be sent, on top of the device's own latency.
    var bufferMs: Double { get }
    /// Nil until the device has reported in.
    var status: NodeStatus? { get }
    func play(_ plans: [OutputPlan])
    func play(_ chirp: ChirpCommand)
    func sendAudio(_ chunk: Data)
    /// Records with the device's microphone. Nil if it has none or never answers.
    func listen(_ command: ListenCommand) async -> ChirpReport?
}

/// The leader's own outputs.
final class LocalHost: SpeakerHost {
    let id = SpeakerRoster.leader
    let name = HostNames.computerName
    let kind = SpeakerKind.mac
    let bufferMs = 50.0
    let outputs = OutputBank()

    init() {
        // The leader's host clock *is* cluster time.
        outputs.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
    }

    var status: NodeStatus? {
        NodeStatus(clock: ClockStats(samples: 1), outputs: outputs.statuses, devices: outputs.devices)
    }

    func play(_ plans: [OutputPlan]) { outputs.apply(plans) }
    func play(_ chirp: ChirpCommand) { outputs.play(chirp) }
    /// The source feeds local outputs directly.
    func sendAudio(_ chunk: Data) {}
    func listen(_ command: ListenCommand) async -> ChirpReport? { await outputs.listen(command) { $0 } }
}

/// Another Mac, or an iPhone running the app.
final class FollowerHost: SpeakerHost {
    let hello: NodeHello
    private let connection: LinkConnection
    private let state: Mutex<(status: NodeStatus?, listening: (id: UInt64, reply: CheckedContinuation<ChirpReport?, Never>)?)>

    init(hello: NodeHello, connection: LinkConnection, status: NodeStatus? = nil) {
        self.hello = hello
        self.connection = connection
        state = Mutex((status, nil))
    }

    var id: String { hello.nodeID }
    var name: String { hello.name }
    var kind: SpeakerKind { hello.kind ?? .mac }
    let bufferMs = 100.0
    var status: NodeStatus? { state.withLock { $0.status } }

    func play(_ plans: [OutputPlan]) { connection.send(.play(plans)) }
    func play(_ chirp: ChirpCommand) { connection.send(.chirp(chirp)) }
    func sendAudio(_ chunk: Data) { connection.sendAudio(chunk) }

    func listen(_ command: ListenCommand) async -> ChirpReport? {
        guard kind == .mac else { return nil }
        return await withCheckedContinuation { reply in
            state.withLock { $0.listening = (command.id, reply) }
            connection.send(.listen(command))
            DispatchQueue.global().asyncAfter(deadline: .now() + command.seconds + 5) { [weak self] in self?.finishListening(nil, command.id) }
        }
    }

    func handle(_ message: ControlMessage) {
        switch message {
        case .status(let status): state.withLock { $0.status = status }
        case .heard(let report): finishListening(report, report.id)
        case .hello, .play, .chirp, .listen: break
        }
    }

    private func finishListening(_ report: ChirpReport?, _ id: UInt64) {
        let reply = state.withLock { state -> CheckedContinuation<ChirpReport?, Never>? in
            guard state.listening?.id == id else { return nil }
            defer { state.listening = nil }
            return state.listening?.reply
        }
        reply?.resume(returning: report)
    }
}

/// A phone, tablet, TV or computer that opened the speaker page in its browser.
final class BrowserHost: SpeakerHost {
    let hello: NodeHello
    /// What to send to the browser. If it can't keep up, the oldest audio is dropped, and of the plans only the newest
    /// is kept.
    let plans: AsyncStream<OutputPlan>
    let chirps: AsyncStream<ChirpCommand>
    let audio: AsyncStream<Data>
    private let newPlan: AsyncStream<OutputPlan>.Continuation
    private let newChirp: AsyncStream<ChirpCommand>.Continuation
    private let newAudio: AsyncStream<Data>.Continuation
    private let state = Mutex<NodeStatus?>(nil)

    init(hello: NodeHello) {
        self.hello = hello
        (plans, newPlan) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        (chirps, newChirp) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
        (audio, newAudio) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(400))
    }

    /// Browsers and followers share one roster, so keep their IDs apart.
    var id: String { "browser-" + hello.nodeID }
    var name: String { hello.name }
    var kind: SpeakerKind { hello.kind ?? .computer }
    let bufferMs = 200.0
    var status: NodeStatus? { state.withLock { $0 } }

    func update(clock: ClockStats, playout: PlayoutStats) {
        let output = OutputStatus(output: OutputPlan.main, device: OutputDevice(uid: "", name: "Browser", kind: kind), playout: playout)
        state.withLock { $0 = NodeStatus(clock: clock, outputs: [output], devices: []) }
    }

    func play(_ plans: [OutputPlan]) {
        if let plan = plans.first { newPlan.yield(plan) }
    }
    func play(_ chirp: ChirpCommand) { newChirp.yield(chirp) }
    func sendAudio(_ chunk: Data) { newAudio.yield(chunk) }
    func listen(_ command: ListenCommand) async -> ChirpReport? { nil }
}
