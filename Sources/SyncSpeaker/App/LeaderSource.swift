import CoreAudio
import Foundation

/// Leader audio pipeline: captured blocks → timestamps → 10 ms chunks → local outputs + every other device.
final class LeaderSource: @unchecked Sendable {
    enum Kind: Equatable {
        /// Everything the Mac plays (AirPlay Receiver, Music.app), muted at the hardware.
        case systemTap
        /// What is plugged into a sound input, such as a console.
        case input(UIState.SoundInput)
        /// Alternating left/right clicks, for sync tests without a music source.
        case testTone
        /// A click on each 7.1 channel in turn.
        case surroundTone

        /// `name` is "tap", "tone", "tone71" or the name of a sound input.
        init?(name: String) {
            switch name {
            case "tap": self = .systemTap
            case "tone": self = .testTone
            case "tone71": self = .surroundTone
            default:
                guard let found = AudioObjectID.inputs().first(where: { $0.input.name == name }) else { return nil }
                self = .input(found.input)
            }
        }

        var input: UIState.SoundInput? { if case .input(let input) = self { input } else { nil } }

        func open() -> any SoundCapture {
            switch self {
            case .systemTap: SystemAudioTap()
            case .input(let input): DeviceInput(input)
            case .testTone: ToneGenerator(channels: 2)
            case .surroundTone: ToneGenerator(channels: 8)
            }
        }
    }

    private let outputs: OutputBank
    /// Opens and closes captures one at a time; guards the next two.
    private let queue = DispatchQueue(label: "syncspeaker.leader.source", qos: .userInitiated)
    private var open: (capture: any SoundCapture, thread: Thread, ended: DispatchSemaphore)?
    private var isRunning = false

    /// Guards everything below.
    private let lock = NSLock()
    private var kind: Kind
    private var status = UIState.Capture()
    private var latency: Double
    private var destinations: [(mask: UInt8, host: any SpeakerHost)] = []

    init(kind: Kind, outputs: OutputBank, latencyMs: Double) {
        self.kind = kind
        self.outputs = outputs
        latency = latencyMs
    }

    var state: UIState.Capture {
        lock.withLock { status }
    }

    /// The sound input in use; nil when it plays what the Mac plays.
    var input: UIState.SoundInput? {
        lock.withLock { kind.input }
    }

    /// Time from capture until the sound leaves the speakers.
    var latencyMs: Double {
        get { lock.withLock { latency } }
        set { lock.withLock { latency = newValue } }
    }

    /// The devices to send audio to, and which channels each one needs.
    var routes: [(mask: UInt8, host: any SpeakerHost)] {
        get { lock.withLock { destinations } }
        set { lock.withLock { destinations = newValue } }
    }

    func start() throws {
        try queue.sync {
            isRunning = true
            try openCapture()
        }
    }

    func stop() {
        queue.sync {
            isRunning = false
            closeCapture()
        }
    }

    /// Plays from something else from now on. Opening it can take a moment; `state` says if that failed.
    func change(to kind: Kind) {
        lock.withLock { self.kind = kind }
        queue.async { [self] in
            guard isRunning else { return }
            closeCapture()
            try? openCapture()
        }
    }

    /// Starts over when the output it captured from is gone or changed between stereo and surround, and when a sound
    /// input is back.
    func restartIfNeeded() {
        queue.sync {
            guard isRunning, open.map({ $0.capture.isStale }) ?? (input != nil) else { return }
            closeCapture()
            try? openCapture()
        }
    }

    private func openCapture() throws {
        let capture = lock.withLock { kind }.open()
        do {
            try capture.start()
        } catch {
            capture.stop()
            lock.withLock { status = UIState.Capture(error: "\(error)") }
            throw error
        }
        lock.withLock { status = UIState.Capture(active: true, sampleRate: capture.sampleRate, channels: capture.channels) }
        let ended = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            Thread.becomeRealTime()
            self?.run(capture)
            ended.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "syncspeaker.leader.source"
        thread.start()
        open = (capture, thread, ended)
    }

    private func closeCapture() {
        guard let (capture, thread, ended) = open else { return }
        open = nil
        thread.cancel()
        // The outputs take audio from one thread at a time.
        ended.wait()
        capture.stop()
        lock.withLock { status.active = false }
    }

    private func run(_ capture: any SoundCapture) {
        let (sampleRate, channels) = (capture.sampleRate, capture.channels)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: BlockQueue.maxFrames * channels)
        defer { buffer.deallocate() }
        var timestamper = StreamTimestamper(sampleRate: sampleRate)
        var chunker = StreamChunker(channels: channels)
        let epoch = UInt32.random(in: 1...UInt32.max)
        var peak: Float = 0
        var peakFrames = 0

        while !Thread.current.isCancelled {
            guard let block = capture.pop(into: buffer) else {
                usleep(2_000)
                continue
            }
            let samples = UnsafeBufferPointer(start: buffer, count: block.frames * channels)

            for sample in samples { peak = max(peak, abs(sample)) }
            peakFrames += block.frames
            if peakFrames >= Int(sampleRate / 5) {
                // Peak meter with ~15 dB/s release so short transients stay readable.
                lock.withLock {
                    status.levelDb = max(decibels(peak), status.levelDb - 3)
                    status.dropped = capture.droppedBlocks
                }
                peak = 0
                peakFrames = 0
            }

            let index = timestamper.place(hostNs: block.hostNs, frames: block.frames)
            let latencyNs = Int64(latencyMs * 1e6)
            let routes = routes
            chunker.append(frameIndex: index, samples: samples) { start, samples in
                let header = AudioChunkHeader(sampleRate: UInt32(sampleRate), channels: channels, epoch: epoch, frameIndex: start,
                                              ptsNs: timestamper.presentationNs(for: start) + latencyNs,
                                              nsPerFrame: timestamper.nsPerFrame)
                outputs.ingest(header, samples)
                var encoded: [UInt8: Data] = [:]
                for route in routes {
                    let chunk = encoded[route.mask] ?? header.encode(samples, mask: route.mask)
                    encoded[route.mask] = chunk
                    route.host.sendAudio(chunk)
                }
            }
        }
    }
}

extension Thread {
    /// Schedules the current thread like Core Audio's own. With a sound input there are only about 20 ms to spare, and
    /// on a busy Mac an ordinary thread can wait longer than that for its turn.
    static func becomeRealTime() {
        let ticksPerMs = 1e6 / Double(HostClock.ns(hostTime: 1_000_000)) * 1e6
        var policy = thread_time_constraint_policy_data_t(period: UInt32(5 * ticksPerMs), computation: UInt32(ticksPerMs),
                                                          constraint: UInt32(3 * ticksPerMs), preemptible: 1)
        let size = MemoryLayout.size(ofValue: policy) / MemoryLayout<integer_t>.size
        _ = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: size) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0,
                                  mach_msg_type_number_t(size))
            }
        }
    }
}

/// Paced synthetic source: a 20 ms 1 kHz tone burst every 500 ms, on each channel in turn.
private final class ToneGenerator: SoundCapture, @unchecked Sendable {
    let sampleRate = 48_000.0
    let channels: Int
    let droppedBlocks = 0
    let isStale = false
    private var framesProduced: Int64 = 0
    private var startNs: Int64?

    init(channels: Int) {
        self.channels = channels
    }

    func start() {}
    func stop() {}

    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? {
        let now = HostClock.nowNs()
        let start = startNs ?? now
        startNs = start
        let due = Int64(Double(now - start) / 1e9 * sampleRate)
        let frames = Int(min(Int64(BlockQueue.maxFrames), due - framesProduced))
        guard frames >= 256 else { return nil }
        let half = Int64(sampleRate / 2)
        let burst = Int64(sampleRate * 0.02)
        for f in 0..<frames {
            let n = framesProduced + Int64(f)
            let phase = n % half
            let env = phase < burst ? Float(sin(Double.pi * Double(phase) / Double(burst))) : 0
            let s = env * 0.5 * Float(sin(2 * Double.pi * 1_000 * Double(n) / sampleRate))
            let active = Int(n / half) % channels
            for c in 0..<channels { buffer[f * channels + c] = c == active ? s : 0 }
        }
        let hostNs = start + Int64(Double(framesProduced) / sampleRate * 1e9)
        framesProduced += Int64(frames)
        return (frames, hostNs)
    }
}
