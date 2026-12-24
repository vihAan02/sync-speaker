import Foundation

/// Leader audio pipeline: source blocks → timestamps → 10 ms chunks → local timeline + followers.
final class LeaderSource: @unchecked Sendable {
    enum Kind: String {
        /// Everything the Mac plays (AirPlay Receiver, Music.app), muted at the hardware.
        case systemTap = "tap"
        /// Alternating left/right clicks, for sync tests without a music source.
        case testTone = "tone"
    }

    private let kind: Kind
    private let engine: PlayoutEngine
    private let link: LinkServer
    private let settings: SettingsStore
    private let tap = SystemAudioTap()
    private var thread: Thread?
    private let lock = NSLock()
    private var capture = UIState.Capture()

    init(kind: Kind, engine: PlayoutEngine, link: LinkServer, settings: SettingsStore) {
        self.kind = kind
        self.engine = engine
        self.link = link
        self.settings = settings
    }

    var state: UIState.Capture {
        var state = lock.withLock { capture }
        state.dropped = tap.droppedBlocks
        return state
    }

    func start() throws {
        if kind == .systemTap {
            do {
                try tap.start()
            } catch {
                lock.withLock { capture.error = "\(error)" }
                throw error
            }
        }
        let rate = kind == .systemTap ? tap.sampleRate : 48_000
        lock.withLock { capture = UIState.Capture(active: true, sampleRate: rate) }
        let thread = Thread { [weak self] in self?.run(sampleRate: rate) }
        thread.qualityOfService = .userInteractive
        thread.name = "syncspeaker.leader.source"
        thread.start()
        self.thread = thread
    }

    func stop() {
        thread?.cancel()
        thread = nil
        tap.stop()
        lock.withLock { capture.active = false }
    }

    private func run(sampleRate: Double) {
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: SystemAudioTap.maxBlockFrames * 2)
        defer { buffer.deallocate() }
        var timestamper = StreamTimestamper(sampleRate: sampleRate)
        var chunker = StreamChunker()
        var tone = ToneGenerator(sampleRate: sampleRate)
        let epoch = UInt32.random(in: 1...UInt32.max)
        var peak: Float = 0
        var peakFrames = 0

        while !Thread.current.isCancelled {
            guard let block = kind == .systemTap ? tap.pop(into: buffer) : tone.next(into: buffer) else {
                usleep(2_000)
                continue
            }
            let stereo = UnsafeBufferPointer(start: buffer, count: block.frames * 2)

            for sample in stereo { peak = max(peak, abs(sample)) }
            peakFrames += block.frames
            if peakFrames >= Int(sampleRate / 5) {
                // Peak meter with ~15 dB/s release so short transients stay readable.
                lock.withLock { capture.levelDb = max(decibels(peak), capture.levelDb - 3) }
                peak = 0
                peakFrames = 0
            }

            let index = timestamper.place(hostNs: block.hostNs, frames: block.frames)
            let latencyNs = Int64(settings.playoutLatencyMs * 1e6)
            chunker.append(frameIndex: index, stereo: stereo) { start, samples in
                let header = AudioChunkHeader(sampleRate: UInt32(sampleRate), epoch: epoch, frameIndex: start,
                                              ptsNs: timestamper.presentationNs(for: start) + latencyNs,
                                              nsPerFrame: timestamper.nsPerFrame)
                engine.ingest(header: header, samples: samples)
                link.broadcastAudio(header.encode(samples))
            }
        }
    }
}

/// Paced synthetic source: a 20 ms 1 kHz tone burst every 500 ms, alternating left and right.
private struct ToneGenerator {
    let sampleRate: Double
    private var framesProduced: Int64 = 0
    private var startNs: Int64?

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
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
            let left = (n / half) % 2 == 0
            buffer[f * 2] = left ? s : 0
            buffer[f * 2 + 1] = left ? 0 : s
        }
        let hostNs = start + Int64(Double(framesProduced) / sampleRate * 1e9)
        framesProduced += Int64(frames)
        return (frames, hostNs)
    }
}
