import CDSP
import Foundation
import Testing
@testable import SyncSpeaker

extension PlayoutEngine {
    /// Renders the left output.
    func render(hostNs: Int64, into buffer: inout [Float], sampleRate: Double) {
        let stereo = renderStereo(hostNs: hostNs, frames: buffer.count, sampleRate: sampleRate)
        for i in buffer.indices { buffer[i] = stereo[i * 2] }
    }

    func renderStereo(hostNs: Int64, frames: Int, sampleRate: Double = 48_000) -> [Float] {
        var stereo = [Float](repeating: 0, count: frames * 2)
        ss_playout_render(playout, hostNs, &stereo, Int32(frames), sampleRate)
        return stereo
    }
}

extension SpeakerRender {
    static let left = SpeakerRender(role: .left, mix: [[1, 0], [1, 0]])
    static let right = SpeakerRender(role: .right, mix: [[0, 1], [0, 1]])
}

/// Drives a PlayoutEngine the way the real system does: a "leader" produces timestamped chunks and an
/// "output device" renders against its own (drifting) sample clock.
struct PlayoutSimulation {
    let engine = PlayoutEngine()
    let sourceRate = 48_000.0
    let outputRate: Double
    let outputDriftPpm: Double
    var playoutLatencyNs: Int64 = 300_000_000
    let tone = 441.0

    var sourceFrames: Int64 = 0
    var hostNs: Int64 = 1_000_000_000_000
    var outputFramesRendered: Int64 = 0

    init(outputRate: Double = 48_000, outputDriftPpm: Double = 0) {
        self.outputRate = outputRate
        self.outputDriftPpm = outputDriftPpm
        engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        engine.setRender(.left)
    }

    func sourceSample(_ frame: Int64) -> Float {
        Float(sin(2 * Double.pi * tone * Double(frame) / sourceRate)) * 0.5
    }

    /// Produces source audio up to `untilNs` + playout latency, 480 frames at a time.
    mutating func feed(untilNs: Int64, startNs: Int64) {
        let npf = 1e9 / sourceRate
        while Double(sourceFrames) * npf + Double(startNs) < Double(untilNs + playoutLatencyNs + 100_000_000) {
            var chunk = [Float](repeating: 0, count: 960)
            for i in 0..<480 {
                let s = sourceSample(sourceFrames + Int64(i))
                chunk[i * 2] = s
                chunk[i * 2 + 1] = -s
            }
            let pts = startNs + Int64(Double(sourceFrames) * npf) + playoutLatencyNs
            let header = AudioChunkHeader(sampleRate: 48_000, epoch: 1, frameIndex: sourceFrames, ptsNs: pts, nsPerFrame: npf)
            chunk.withUnsafeBufferPointer { engine.ingest(header: header, samples: $0) }
            sourceFrames += 480
        }
    }

    /// Renders `seconds` of output; returns (output samples, host time of each block start).
    mutating func run(seconds: Double, block: Int = 512, startNs: Int64) -> [(hostNs: Int64, samples: [Float])] {
        var out: [(Int64, [Float])] = []
        let blocks = Int(seconds * outputRate) / block
        // The device's true period differs from nominal by the drift.
        let truePeriodNs = 1e9 / (outputRate * (1 + outputDriftPpm * 1e-6))
        var buffer = [Float](repeating: 0, count: block)
        for _ in 0..<blocks {
            let host = hostNs + Int64(Double(outputFramesRendered) * truePeriodNs)
            feed(untilNs: host, startNs: startNs)
            engine.render(hostNs: host, into: &buffer, sampleRate: outputRate)
            out.append((host, buffer))
            outputFramesRendered += Int64(block)
        }
        return out
    }
}

@Suite struct PlayoutEngineTests {
    /// Phase error (seconds) between rendered audio and the ideal source at that time.
    func alignmentError(_ blocks: [(hostNs: Int64, samples: [Float])], sim: PlayoutSimulation, startNs: Int64,
                        truePeriodNs: Double) -> Double {
        // Cross-correlate the last block against the ideal tone at lags within half a tone period.
        let (host, samples) = blocks.last!
        var bestLag = 0.0
        var best = -Double.infinity
        for lagUs in stride(from: -1000.0, through: 1000.0, by: 5) {
            var acc = 0.0
            for (k, y) in samples.enumerated() {
                let emitNs = Double(host) + Double(k) * truePeriodNs
                let sourceTime = (emitNs - Double(sim.playoutLatencyNs) - Double(startNs)) / 1e9 + lagUs * 1e-6
                acc += Double(y) * sin(2 * Double.pi * sim.tone * sourceTime)
            }
            if acc > best {
                best = acc
                bestLag = lagUs
            }
        }
        return bestLag * 1e-6
    }

    @Test func locksAndTracksDriftingOutputClock() {
        var sim = PlayoutSimulation(outputDriftPpm: 80)
        let start = sim.hostNs
        let blocks = sim.run(seconds: 120, startNs: start)
        let stats = sim.engine.stats()
        #expect(stats.locked)
        #expect(abs(stats.errorMs) < 0.2, "error \(stats.errorMs) ms")
        #expect(abs(stats.ratioPpm + 80) < 10, "correction \(stats.ratioPpm) ppm")
        #expect(stats.resyncs == 0)
        let lag = alignmentError(blocks, sim: sim, startNs: start, truePeriodNs: 1e9 / (48_000 * (1 + 80e-6)))
        #expect(abs(lag) < 0.0002, "audible alignment error \(lag * 1000) ms")
    }

    @Test func convertsSampleRates() {
        var sim = PlayoutSimulation(outputRate: 44_100)
        let start = sim.hostNs
        let blocks = sim.run(seconds: 5, block: 441, startNs: start)
        #expect(sim.engine.stats().underruns == 0)
        let lag = alignmentError(blocks, sim: sim, startNs: start, truePeriodNs: 1e9 / 44_100)
        #expect(abs(lag) < 0.0002)
    }

    @Test func latencyChangeResyncsQuickly() {
        var sim = PlayoutSimulation()
        let start = sim.hostNs
        _ = sim.run(seconds: 2, startNs: start)
        // The leader lowers playout latency by 10 ms: new chunks carry earlier timestamps.
        sim.playoutLatencyNs -= 10_000_000
        _ = sim.run(seconds: 1, startNs: start)
        let stats = sim.engine.stats()
        #expect(stats.resyncs == 1)
        #expect(abs(stats.errorMs) < 0.1, "should jump, not slew for ~50 s; error \(stats.errorMs) ms")
    }

    @Test func spatialDelayIsSlewLimited() {
        var sim = PlayoutSimulation()
        let start = sim.hostNs
        _ = sim.run(seconds: 1, startNs: start)
        sim.engine.setRender(SpeakerRender(role: .left, delaySeconds: 0.004, mix: SpeakerRender.left.mix))
        _ = sim.run(seconds: 2, startNs: start)
        let partial = sim.engine.stats().delayMs
        #expect(abs(partial - 2.0) < 0.05, "1 ms/s slew should reach ~2 ms after 2 s, got \(partial)")
        _ = sim.run(seconds: 3, startNs: start)
        #expect(abs(sim.engine.stats().delayMs - 4.0) < 1e-6)
        #expect(sim.engine.stats().resyncs == 0)
    }

    @Test func channelRoutingSelectsSourceChannel() {
        var sim = PlayoutSimulation()
        let start = sim.hostNs
        let left = sim.run(seconds: 1, startNs: start).last!.samples
        sim.engine.setRender(.right)
        let right = sim.run(seconds: 2, startNs: start).last!.samples
        #expect(left.contains { abs($0) > 0.3 })
        // Right channel is the inverted tone.
        let host = sim.hostNs + Int64(Double(sim.outputFramesRendered - 512) * 1e9 / 48_000)
        let ideal = (0..<512).map { k -> Float in
            let t = (Double(host) + Double(k) * 1e9 / 48_000 - Double(sim.playoutLatencyNs) - Double(start)) / 1e9
            return -Float(sin(2 * Double.pi * sim.tone * t)) * 0.5
        }
        let err = zip(right, ideal).map { abs($0 - $1) }.max()!
        #expect(err < 0.02, "max deviation \(err)")
    }

    @Test func overlayStartsAtScheduledClusterTime() {
        let engine = PlayoutEngine()
        engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        engine.setOutputLatency(seconds: 0.010)
        let click = [Float](repeating: 1, count: 48)
        // Output stage host time 0 → leaves the speaker at 10 ms. Schedule at 30 ms → frame 960.
        #expect(engine.scheduleOverlay(click, sampleRate: 48_000, startClusterNs: 30_000_000))
        var buffer = [Float](repeating: 0, count: 2048)
        engine.render(hostNs: 0, into: &buffer, sampleRate: 48_000)
        #expect(buffer.firstIndex { $0 > 0.5 } == 960)
    }

    @Test func silentWithoutAClockMap() {
        var sim = PlayoutSimulation()
        let start = sim.hostNs
        sim.engine.setClockMap(nil)
        // Nor is there any telling when a chirp is due.
        #expect(sim.engine.scheduleOverlay([1, 1, 1, 1], sampleRate: 48_000, startClusterNs: 0))
        #expect(sim.run(seconds: 1, startNs: start).allSatisfy { $0.samples.allSatisfy { $0 == 0 } })
        #expect(!sim.engine.stats().locked)
        #expect(sim.engine.stats().underruns == 0)

        sim.engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        #expect(sim.run(seconds: 1, startNs: start).last!.samples.contains { abs($0) > 0.3 })
        #expect(sim.engine.stats().locked)

        sim.engine.setClockMap(nil)
        #expect(sim.run(seconds: 0.1, startNs: start).allSatisfy { $0.samples.allSatisfy { $0 == 0 } })
        #expect(!sim.engine.stats().locked)
    }

    @Test func epochChangeResetsTimeline() throws {
        var sim = PlayoutSimulation()
        let start = sim.hostNs
        _ = sim.run(seconds: 1, startNs: start)
        #expect(sim.engine.stats().locked)
        let header = AudioChunkHeader(sampleRate: 48_000, epoch: 2, frameIndex: 0, ptsNs: 0, nsPerFrame: 1e9 / 48_000)
        [Float](repeating: 0, count: 960).withUnsafeBufferPointer { sim.engine.ingest(header: header, samples: $0) }
        var buffer = [Float](repeating: 0, count: 512)
        sim.engine.render(hostNs: sim.hostNs, into: &buffer, sampleRate: 48_000)
        #expect(buffer.allSatisfy { $0 == 0 })
    }
}

/// What each role plays, through the real renderer.
@Suite struct SpeakerFeedTests {
    /// Plays `source(channel, seconds)` through an engine for `seconds` and returns the last `tail` seconds, left and right.
    func play(_ render: SpeakerRender, channels: Int = 2, seconds: Double = 3, tail: Double = 0.5,
              source: (Int, Double) -> Double) -> (left: [Float], right: [Float]) {
        let engine = PlayoutEngine()
        engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        engine.setRender(render)
        var left: [Float] = [], right: [Float] = []
        let block = 480
        for index in 0..<Int(seconds * 48_000) / block {
            let start = index * block
            let samples = (0..<block * channels).map { Float(source($0 % channels, Double(start + $0 / channels) / 48_000)) }
            let header = AudioChunkHeader(sampleRate: 48_000, channels: channels, epoch: 1, frameIndex: Int64(start),
                                          ptsNs: Int64(start) * 1_000_000_000 / 48_000 + 100_000_000, nsPerFrame: 1e9 / 48_000)
            samples.withUnsafeBufferPointer { engine.ingest(header: header, samples: $0) }
            let out = engine.renderStereo(hostNs: Int64(start) * 1_000_000_000 / 48_000 + 50_000_000, frames: block)
            for f in 0..<block {
                left.append(out[f * 2])
                right.append(out[f * 2 + 1])
            }
        }
        let count = Int(tail * 48_000)
        return (left.suffix(count), right.suffix(count))
    }

    func level(_ samples: [Float]) -> Double {
        sqrt(samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count)) * 2.0.squareRoot()
    }

    func sine(_ hz: Double, _ t: Double) -> Double { sin(2 * .pi * hz * t) }

    @Test func stereoKeepsLeftAndRightApart() {
        let out = play(SpeakerRender()) { channel, t in channel == 0 ? sine(440, t) * 0.5 : 0 }
        #expect(abs(level(out.left) - 0.5) < 0.01)
        #expect(level(out.right) == 0)
    }

    @Test func surroundRolesPlayTheirOwnChannel() {
        let roles: Set<SpeakerRole> = [.left, .right, .center, .sideLeft, .sideRight, .backLeft, .backRight, .subwoofer]
        let order: [SpeakerRole] = [.left, .right, .center, .subwoofer, .sideLeft, .sideRight, .backLeft, .backRight]
        for (index, role) in order.enumerated() where role != .subwoofer {
            let render = SurroundMix.render(role, among: roles, channels: 8, band: [])
            // Every channel plays its own pitch, so a wrong channel would show up as the wrong waveform.
            let out = play(render, channels: 8, seconds: 1) { channel, t in sine(300 + 100 * Double(channel), t) * 0.4 }
            let expected = render.mix[0][index] * 0.4
            #expect(abs(level(out.left) - expected) < 0.01, "\(role)")
            #expect(render.mix[0].filter { $0 != 0 }.count == 1, "\(role) should play one channel")
        }
    }

    @Test func subwooferPlaysOnlyBass() {
        let render = SurroundMix.render(.subwoofer, among: [.left, .right, .subwoofer], channels: 2, band: [])
        #expect(level(play(render) { _, t in sine(50, t) * 0.5 }.left) > 0.48)
        #expect(level(play(render) { _, t in sine(1_000, t) * 0.5 }.left) < 0.001)
    }

    @Test func bandPlaysOnlyItsRange() {
        let render = SurroundMix.render(.band, among: [.stereo, .band], channels: 2, band: [500, 4_000])
        let levels = [60, 250, 1_400, 8_000, 15_000].map { hz in level(play(render) { _, t in sine(hz, t) * 0.5 }.left) }
        #expect(levels[0] < 0.001 && levels[1] < 0.05, "\(levels)")
        #expect(abs(levels[2] - 0.5) < 0.02, "\(levels)")
        #expect(levels[3] < 0.05 && levels[4] < 0.005, "\(levels)")
    }

    @Test func effectsPlayHitsButNotSteadySound() {
        let render = SurroundMix.render(.effects, among: [.stereo, .effects], channels: 2, band: [])
        let steady = level(play(render) { _, t in sine(1_000, t) * 0.3 }.left)
        #expect(steady < 0.01, "steady sound came through at \(steady)")
        // The same tone with a loud 60 ms hit every second.
        let hits = play(render, tail: 1) { _, t in sine(1_000, t) * (t.truncatingRemainder(dividingBy: 1) < 0.06 ? 0.9 : 0.05) }.left
        #expect(hits.map(abs).max()! > 0.7, "a hit should come through at full level")
        let between = Array(hits[24_000..<40_000])
        #expect(level(between) < 0.01, "sound between hits came through at \(level(between))")
    }

    @Test func movingTheBandDoesNotClick() {
        let engine = PlayoutEngine()
        engine.setClockMap(ClockMap(localRefNs: 0, clusterRefNs: 0, rate: 1))
        var last: Float = 0, jump: Float = 0
        for index in 0..<300 {
            let start = index * 480
            engine.setRender(SurroundMix.render(.band, among: [.band], channels: 2, band: [200 + Double(index), 4_000 + 10 * Double(index)]))
            let samples = (0..<960).map { Float(sine(1_000, Double(start + $0 / 2) / 48_000)) * 0.5 }
            let header = AudioChunkHeader(sampleRate: 48_000, epoch: 1, frameIndex: Int64(start),
                                          ptsNs: Int64(start) * 1_000_000_000 / 48_000 + 100_000_000, nsPerFrame: 1e9 / 48_000)
            samples.withUnsafeBufferPointer { engine.ingest(header: header, samples: $0) }
            let out = engine.renderStereo(hostNs: Int64(start) * 1_000_000_000 / 48_000 + 50_000_000, frames: 480)
            for f in 0..<480 {
                if index > 100 { jump = max(jump, abs(out[f * 2] - last)) }
                last = out[f * 2]
            }
        }
        // A 1 kHz sine at half scale moves at most 0.066 per sample.
        #expect(jump < 0.08, "largest step \(jump)")
    }
}

@Suite struct StreamTimestamperTests {
    @Test func recoversCaptureRateFromJitteryTimestamps() {
        var ts = StreamTimestamper(sampleRate: 48_000)
        var rng = TestRNG(state: 0x5EED)
        let truePeriod = 1e9 / (48_000 * (1 - 35e-6))
        var frames: Int64 = 0
        for _ in 0..<2_000 {
            let ideal = 10_000_000_000 + Int64(Double(frames) * truePeriod)
            let jitter = Int64.random(in: -400_000...400_000, using: &rng)
            let index = ts.place(hostNs: ideal + jitter, frames: 512)
            #expect(index == frames)
            frames += 512
        }
        // ±400 µs uniform jitter over a ~10 s window bounds the slope to a few ppm.
        #expect(abs(ts.nsPerFrame / truePeriod - 1) < 10e-6)
        let predicted = ts.presentationNs(for: frames)
        let ideal = 10_000_000_000 + Int64(Double(frames) * truePeriod)
        #expect(abs(predicted - ideal) < 100_000)
    }

    @Test func gapAdvancesFrameIndex() {
        var ts = StreamTimestamper(sampleRate: 48_000)
        let period = 1e9 / 48_000
        var host: Int64 = 0
        for i in 0..<100 {
            _ = ts.place(hostNs: host, frames: 480)
            host += Int64(480 * period)
            if i == 99 { host += 100_000_000 } // 100 ms stall
        }
        let index = ts.place(hostNs: host, frames: 480)
        #expect(abs(index - (100 * 480 + 4_800)) <= 1)
    }

    @Test func chunkerProducesContiguousFixedChunks() {
        var chunker = StreamChunker()
        var emitted: [(Int64, Int)] = []
        let block = [Float](repeating: 0.25, count: 512 * 2)
        for i in 0..<10 {
            block.withUnsafeBufferPointer { buf in
                chunker.append(frameIndex: Int64(i * 512), samples: buf) { emitted.append(($0, $1.count / 2)) }
            }
        }
        #expect(emitted.count == 10)
        #expect(emitted.allSatisfy { $0.1 == 480 })
        #expect(zip(emitted, emitted.dropFirst()).allSatisfy { $0.0 + 480 == $1.0 })
    }
}
