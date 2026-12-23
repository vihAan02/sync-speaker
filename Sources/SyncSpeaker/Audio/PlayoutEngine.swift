import CDSP
import Foundation
import Synchronization

/// Swift owner of the C playout renderer.
///
/// Threading: `ingest` from one writer thread, rendering on the audio IO thread, everything else from anywhere.
final class PlayoutEngine: @unchecked Sendable {
    /// For IO callbacks, which must not touch Swift objects.
    let playout = ss_playout_create(1 << 18, 96_000 * 2)!
    private var epoch: UInt32?
    private let offsets = Mutex((latency: 0.0, trim: 0.0))

    deinit { ss_playout_destroy(playout) }

    /// Stores interleaved stereo samples. Resets the timeline when the stream epoch changes.
    func ingest(header: AudioChunkHeader, samples: UnsafeBufferPointer<Float>) {
        if epoch != header.epoch {
            epoch = header.epoch
            ss_playout_reset(playout)
        }
        ss_playout_write(playout, header.frameIndex, samples.baseAddress, Int32(samples.count / 2), header.ptsNs, header.nsPerFrame)
    }

    /// Decodes an audio link frame payload (header + samples) and ingests it.
    func ingest(chunk: Data) {
        guard let (header, samples) = AudioChunkHeader.decode(chunk) else { return }
        samples.withUnsafeBufferPointer { ingest(header: header, samples: $0) }
    }

    func setClockMap(_ map: ClockMap) {
        ss_playout_set_clock_map(playout, map.localRefNs, map.clusterRefNs, map.rate)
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
        let (left, right): (Float, Float) = switch render.channel {
        case .left: (1, 0)
        case .right: (0, 1)
        case .mono: (0.5, 0.5)
        }
        ss_playout_set_render(playout, render.delaySeconds, Float(render.gain), left, right)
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
            gain: Double(s.gain), mixL: Double(s.mix_l), mixR: Double(s.mix_r), peakDb: decibels(s.peak),
            underruns: Int(s.underruns), resyncs: Int(s.resyncs), outputLatencyMs: latency * 1000, trimMs: trim * 1000)
    }
}

/// Peak level in dBFS, no lower than -120.
func decibels(_ peak: Float) -> Double {
    peak > 0 ? max(-120, 20 * log10(Double(peak))) : -120
}
