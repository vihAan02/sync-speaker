import Foundation

/// Leader audio pipeline: source blocks → timestamps → 10 ms chunks → local outputs + every other device.
final class LeaderSource: @unchecked Sendable {
    enum Kind: String {
        /// Everything the Mac plays (AirPlay Receiver, Music.app), muted at the hardware.
        case systemTap = "tap"
        /// Alternating left/right clicks, for sync tests without a music source.
        case testTone = "tone"
        /// A click on each 7.1 channel in turn.
        case surroundTone = "tone71"
    }

    private let kind: Kind
    private let outputs: OutputBank
    private var tap: SystemAudioTap?
    private var thread: Thread?

    /// Guards everything below.
    private let lock = NSLock()
    private var capture = UIState.Capture()
    private var latency: Double
    private var destinations: [(mask: UInt8, host: any SpeakerHost)] = []

    init(kind: Kind, outputs: OutputBank, latencyMs: Double) {
        self.kind = kind
        self.outputs = outputs
        latency = latencyMs
    }

    var state: UIState.Capture {
        lock.withLock { capture }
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
        var tap: SystemAudioTap?
        if kind == .systemTap {
            tap = SystemAudioTap()
            do {
                try tap!.start()
            } catch {
                lock.withLock { capture = UIState.Capture(error: "\(error)") }
                throw error
            }
        }
        let rate = tap?.sampleRate ?? 48_000
        let channels = tap?.channels ?? (kind == .surroundTone ? 8 : 2)
        lock.withLock { capture = UIState.Capture(active: true, sampleRate: rate, channels: channels) }
        let thread = Thread { [weak self, tap] in self?.run(tap: tap, sampleRate: rate, channels: channels) }
        thread.qualityOfService = .userInteractive
        thread.name = "syncspeaker.leader.source"
        thread.start()
        self.tap = tap
        self.thread = thread
    }

    func stop() {
        thread?.cancel()
        thread = nil
        tap?.stop()
        tap = nil
        lock.withLock { capture.active = false }
    }

    /// Starts over when the output it captured from is gone or changed between stereo and surround.
    func restartIfNeeded() {
        guard tap?.isStale == true else { return }
        stop()
        try? start()
    }

    private func run(tap: SystemAudioTap?, sampleRate: Double, channels: Int) {
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: SystemAudioTap.maxBlockFrames * channels)
        defer { buffer.deallocate() }
        var timestamper = StreamTimestamper(sampleRate: sampleRate)
        var chunker = StreamChunker(channels: channels)
        var tone = ToneGenerator(sampleRate: sampleRate, channels: channels)
        let epoch = UInt32.random(in: 1...UInt32.max)
        var peak: Float = 0
        var peakFrames = 0

        while !Thread.current.isCancelled {
            guard let block = tap == nil ? tone.next(into: buffer) : tap!.pop(into: buffer) else {
                usleep(2_000)
                continue
            }
            let samples = UnsafeBufferPointer(start: buffer, count: block.frames * channels)

            for sample in samples { peak = max(peak, abs(sample)) }
            peakFrames += block.frames
            if peakFrames >= Int(sampleRate / 5) {
                // Peak meter with ~15 dB/s release so short transients stay readable.
                lock.withLock {
                    capture.levelDb = max(decibels(peak), capture.levelDb - 3)
                    capture.dropped = tap?.droppedBlocks ?? 0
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

/// Paced synthetic source: a 20 ms 1 kHz tone burst every 500 ms, on each channel in turn.
private struct ToneGenerator {
    let sampleRate: Double
    let channels: Int
    private var framesProduced: Int64 = 0
    private var startNs: Int64?

    init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
    }

    mutating func next(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? {
        let now = HostClock.nowNs()
        let start = startNs ?? now
        startNs = start
        let due = Int64(Double(now - start) / 1e9 * sampleRate)
        let frames = Int(min(Int64(SystemAudioTap.maxBlockFrames), due - framesProduced))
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
