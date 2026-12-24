import CDSP
import CoreAudio
import Foundation
import Synchronization

/// Swift owner of the C playout renderer.
///
/// Threading: `ingest` from one writer thread, rendering on the audio IO thread, everything else from anywhere.
final class PlayoutEngine: @unchecked Sendable {
    /// For IO callbacks, which must not touch Swift objects.
    let renderer = PlayoutRenderer()
    var playout: OpaquePointer { renderer.playout }
    private static let maxChannels = Int(SS_MAX_CHANNELS)
    private var epoch: UInt32?
    private let offsets = Mutex((latency: 0.0, trim: 0.0))

    deinit { renderer.destroy() }

    /// Stores interleaved samples. Resets the timeline when the stream epoch changes.
    func ingest(header: AudioChunkHeader, samples: UnsafeBufferPointer<Float>) {
        if epoch != header.epoch {
            epoch = header.epoch
            ss_playout_reset(playout, Int32(header.channels))
        }
        ss_playout_write(playout, header.frameIndex, samples.baseAddress, Int32(samples.count / header.channels), header.ptsNs,
                         header.nsPerFrame)
    }

    func apply(_ plan: OutputPlan) {
        setRender(plan.render)
        setTrim(seconds: plan.trimSeconds)
        setMaster(plan.volume)
    }

    /// Silent without a clock map. Call from one thread at a time.
    func setClockMap(_ map: ClockMap?) {
        if let map {
            ss_playout_set_clock_map(playout, map.localRefNs, map.clusterRefNs, map.rate)
        } else {
            ss_playout_clear_clock_map(playout)
        }
    }

    func setOutputLatency(seconds: Double) {
        offsets.withLock { $0.latency = seconds }
        ss_playout_set_output_latency_ns(playout, Int64(seconds * 1e9))
    }

    /// Extra real-world latency of this node beyond what the device reports (from acoustic calibration).
    func setTrim(seconds: Double) {
        offsets.withLock { $0.trim = seconds }
        ss_playout_set_trim_ns(playout, Int64(seconds * 1e9))
    }

    func setRender(_ render: SpeakerRender) {
        var target = ss_render()
        target.delay_s = render.delaySeconds
        target.gain = Float(render.gain)
        target.low_hz = Float(render.lowHz ?? 0)
        target.high_hz = Float(render.highHz ?? 0)
        target.punch = Float(render.punch)
        withUnsafeMutableBytes(of: &target.mix) { bytes in
            let mix = bytes.bindMemory(to: Float.self)
            for (side, weights) in render.mix.prefix(2).enumerated() {
                for (channel, weight) in weights.prefix(Self.maxChannels).enumerated() {
                    mix[side * Self.maxChannels + channel] = Float(weight)
                }
            }
        }
        ss_playout_set_render(playout, &target)
    }

    func setMaster(_ volume: Double) {
        ss_playout_set_master(playout, Float(max(0, min(1, volume))))
    }

    @discardableResult
    func scheduleOverlay(_ mono: [Float], sampleRate: Double, startClusterNs: Int64) -> Bool {
        ss_playout_schedule_overlay(playout, mono, Int32(mono.count), sampleRate, startClusterNs) != 0
    }

    func stats() -> PlayoutStats {
        var s = ss_playout_stats()
        ss_playout_get_stats(playout, &s)
        let (latency, trim) = offsets.withLock { $0 }
        return PlayoutStats(
            locked: s.locked != 0, errorMs: s.error_ms, ratioPpm: s.ratio_ppm, bufferMs: s.buffer_ms, delayMs: s.delay_ms,
            gain: Double(s.gain), peakDb: decibels(s.peak), underruns: Int(s.underruns), resyncs: Int(s.resyncs),
            outputLatencyMs: latency * 1000, trimMs: trim * 1000)
    }
}

/// The audio thread's view of a `PlayoutEngine`: no allocation, no locks, no Swift objects.
struct PlayoutRenderer: @unchecked Sendable {
    fileprivate let playout = ss_playout_create(1 << 18, 96_000 * 2)!
    private static let maxFrames = 8192
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)

    fileprivate func destroy() {
        ss_playout_destroy(playout)
        scratch.deallocate()
    }

    /// Fills the buffers with what is due when they reach the output at `time`.
    func render(into output: UnsafeMutablePointer<AudioBufferList>, at time: AudioTimeStamp, sampleRate: Double) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard let first = buffers.first, first.mNumberChannels > 0 else { return }
        let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), Self.maxFrames)
        guard let hostNs = time.hostNs else {
            for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        ss_playout_render(playout, hostNs, scratch, Int32(frames), sampleRate)
        if buffers.count == 1, first.mNumberChannels == 1 {
            for f in 0..<frames { scratch[f * 2] = (scratch[f * 2] + scratch[f * 2 + 1]) / 2 }
        }
        // Left and right alternate across the device's channels, so none stays silent.
        var side = 0
        for b in buffers {
            let ch = Int(b.mNumberChannels)
            if let data = b.mData?.assumingMemoryBound(to: Float.self) {
                for c in 0..<ch {
                    for f in 0..<frames { data[f * ch + c] = scratch[f * 2 + (side + c) % 2] }
                }
            }
            side += ch
        }
    }
}

extension AudioTimeStamp {
    /// Host time in nanoseconds, if the timestamp carries one.
    var hostNs: Int64? {
        mFlags.contains(.hostTimeValid) ? HostClock.ns(hostTime: mHostTime) : nil
    }
}

/// Peak level in dBFS, no lower than -120.
func decibels(_ peak: Float) -> Double {
    peak > 0 ? max(-120, 20 * log10(Double(peak))) : -120
}
