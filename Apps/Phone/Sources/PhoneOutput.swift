import AVFAudio
import Foundation
import Synchronization

/// Plays on the iPhone's own speakers, or whatever it is connected to.
final class PhoneOutput: SpeakerOutputs, @unchecked Sendable {
    private let engine = PlayoutEngine()
    private let state = Mutex((plan: OutputPlan?.none, device: OutputDevice?.none, problem: String?.none))

    private let queue = DispatchQueue(label: "syncspeaker.output", qos: .userInitiated)
    // Touched only on `queue`.
    private var audio: AVAudioEngine?
    private var timer: DispatchSourceTimer?
    private var interruptions: NSObjectProtocol?

    /// What the leader asked for.
    var plan: OutputPlan? { state.withLock { $0.plan } }
    /// Why it can't play right now, such as a phone call.
    var problem: String? { state.withLock { $0.problem } }

    init() {
        // Playing stops for calls and other apps, and when the output changes. Start again as soon as that is allowed.
        interruptions = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                                               queue: nil) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.ended.rawValue else { return }
            self?.queue.async { self?.connect() }
        }
        timer = repeatingTimer(every: 2, on: queue) { [weak self] in self?.connect() }
    }

    func stop() {
        timer?.cancel()
        interruptions.map(NotificationCenter.default.removeObserver)
        queue.sync {
            audio?.stop()
            audio = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func apply(_ plans: [OutputPlan]) {
        guard let plan = plans.first else { return }
        engine.apply(plan)
        state.withLock { $0.plan = plan }
    }

    func setClockMap(_ map: ClockMap?) { engine.setClockMap(map) }

    func ingest(_ header: AudioChunkHeader, _ samples: UnsafeBufferPointer<Float>) {
        engine.ingest(header: header, samples: samples)
    }

    func play(_ chirp: ChirpCommand) {
        let rate = AVAudioSession.sharedInstance().sampleRate
        engine.scheduleOverlay(Chirp.samples(up: chirp.up, sampleRate: rate, amplitude: 0.35), sampleRate: rate,
                               startClusterNs: chirp.startClusterNs)
    }

    /// The Macs' microphones time this phone, so that it doesn't need microphone access.
    func listen(_ command: ListenCommand, toLocalNs: @Sendable (Int64) -> Int64) async -> ChirpReport {
        ChirpReport(id: command.id, error: "An iPhone doesn't listen")
    }

    var statuses: [OutputStatus] {
        [OutputStatus(output: OutputPlan.main, device: state.withLock { $0.device }, playout: engine.stats())]
    }

    var devices: [OutputDevice] { [] }

    private func connect() {
        let session = AVAudioSession.sharedInstance()
        do {
            if audio?.isRunning != true { audio = try start(session) }
            // The latency changes with the output, for example when headphones are connected.
            engine.setOutputLatency(seconds: session.outputLatency)
            let port = session.currentRoute.outputs.first
            state.withLock {
                $0.device = OutputDevice(uid: port?.uid ?? "", name: port?.portName ?? "Speaker", kind: .phone)
                $0.problem = nil
            }
        } catch {
            state.withLock { $0 = ($0.plan, nil, error.localizedDescription) }
        }
    }

    private func start(_ session: AVAudioSession) throws -> AVAudioEngine {
        // Plays with the ring switch off and the screen locked.
        try session.setCategory(.playback)
        try session.setActive(true)
        let audio = AVAudioEngine()
        let (renderer, rate) = (engine.renderer, session.sampleRate)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let source = AVAudioSourceNode(format: format) { _, time, _, output in
            renderer.render(into: output, at: time.pointee, sampleRate: rate)
            return noErr
        }
        audio.attach(source)
        audio.connect(source, to: audio.mainMixerNode, format: format)
        try audio.start()
        return audio
    }
}
