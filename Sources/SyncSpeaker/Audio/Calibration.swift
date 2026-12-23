import Accelerate
import AVFoundation
import Foundation

/// Two-way acoustic calibration: both speakers chirp in turn, both microphones listen.
enum Calibration {
    /// B chirps this long after A.
    static let staggerSeconds = 0.25

    static func command(nowClusterNs: Int64) -> CalibrationCommand {
        let recordStart = nowClusterNs + 900_000_000
        let chirpA = recordStart + 300_000_000
        return CalibrationCommand(id: .random(in: 1...UInt64.max), recordStartClusterNs: recordStart, recordSeconds: 1,
                                  chirpStartClusterNs: [.a: chirpA, .b: chirpA + Int64(staggerSeconds * 1e9)])
    }

    /// Plays this node's chirp at its scheduled cluster time and reports arrival times in its own recording.
    static func perform(_ command: CalibrationCommand, as speaker: SpeakerID, output: AudioOutput,
                        toLocalNs: (Int64) -> Int64) async -> CalibrationReport {
        var report = CalibrationReport(id: command.id, speaker: speaker)
        do {
            guard let chirpStart = command.chirpStartClusterNs[speaker] else { throw AudioError("no chirp scheduled") }
            let chirp = Chirp.samples(up: speaker == .a, sampleRate: output.sampleRate, amplitude: 0.35)
            output.engine.scheduleOverlay(chirp, sampleRate: output.sampleRate, startClusterNs: chirpStart)
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw AudioError("microphone access denied") }
            let (recording, rate) = try await MicRecorder.record(startHostNs: toLocalNs(command.recordStartClusterNs),
                                                                 seconds: command.recordSeconds)
            guard let up = MatchedFilter.detect(up: true, in: recording, sampleRate: rate),
                  let down = MatchedFilter.detect(up: false, in: recording, sampleRate: rate)
            else { throw AudioError("no chirps detected") }
            guard up.snr > 8, down.snr > 8 else {
                throw AudioError(String(format: "chirps too quiet (SNR %.0f / %.0f)", up.snr, down.snr))
            }
            report.arrivals = [.a: up.time, .b: down.time]
        } catch {
            report.error = "\(error)"
        }
        return report
    }

    /// Solves speaker spacing and residual playback offset (how much later B plays than A) from both recordings.
    ///
    /// Speaker A plays at cluster time T, speaker B at T + stagger. Each node measures, inside its own
    /// recording, `x = arrival(B) - arrival(A)`. Emission latencies ℓ and each node's recording clock cancel:
    ///
    ///     xA = stagger + (ℓB − ℓA) + D        xB = stagger + (ℓB − ℓA) − D
    ///
    /// where D is the acoustic travel time between the nodes.
    static func solve(xA: Double, xB: Double) -> (distanceMeters: Double, bLateBySeconds: Double) {
        (max(0, (xA - xB) / 2) * SyncConstants.speedOfSound, (xA + xB) / 2 - staggerSeconds)
    }
}

enum Chirp {
    /// 50 ms linear sweep between 4 and 16 kHz with a Tukey window. The two speakers sweep in opposite
    /// directions, so their chirps can be told apart in the same recording.
    static func samples(up: Bool, sampleRate: Double, amplitude: Float = 0.5, delay: Double = 0, count: Int? = nil) -> [Float] {
        let duration = 0.05
        let (start, end) = up ? (4_000.0, 16_000.0) : (16_000.0, 4_000.0)
        let k = (end - start) / duration
        return (0..<(count ?? Int((duration * sampleRate).rounded()))).map { i in
            // Evaluated analytically so tests can place chirps at exact fractional delays.
            let t = Double(i) / sampleRate - delay
            guard t >= 0, t < duration else { return 0 }
            let phase = 2 * Double.pi * (start * t + 0.5 * k * t * t)
            return amplitude * Float(sin(phase)) * Float(tukey(t / duration, alpha: 0.2))
        }
    }

    private static func tukey(_ x: Double, alpha: Double) -> Double {
        if x < alpha / 2 { return 0.5 * (1 - cos(2 * .pi * x / alpha)) }
        if x > 1 - alpha / 2 { return 0.5 * (1 - cos(2 * .pi * (1 - x) / alpha)) }
        return 1
    }
}

enum MatchedFilter {
    /// Finds the earliest strong arrival of a chirp: its start in seconds from the start of the recording,
    /// and its peak over the median absolute correlation.
    ///
    /// Reflections can exceed the direct path, so this takes the first envelope peak within 6 dB of the
    /// global maximum rather than the maximum itself.
    static func detect(up: Bool, in recording: [Float], sampleRate: Double) -> (time: Double, snr: Double)? {
        let template = Chirp.samples(up: up, sampleRate: sampleRate)
        guard recording.count > template.count, template.count > 4 else { return nil }
        let count = recording.count - template.count + 1
        var corr = [Float](repeating: 0, count: count)
        vDSP_conv(recording, 1, template, 1, &corr, 1, vDSP_Length(count), vDSP_Length(template.count))

        // Short max-hold turns the carrier-rate oscillation into an envelope.
        let magnitude = corr.map(abs)
        let hold = max(1, Int(sampleRate / 4_000))
        let envelope = (0..<count).map { magnitude[max(0, $0 - hold)...min(count - 1, $0 + hold)].max()! }

        guard let globalMax = envelope.max(), globalMax > 0 else { return nil }
        let threshold = globalMax * Float(pow(10, -6.0 / 20))
        guard let firstAbove = envelope.firstIndex(where: { $0 >= threshold }) else { return nil }
        // Refine to the strongest raw-correlation sample within one hold window of the first crossing.
        let peak = (firstAbove...min(count - 1, firstAbove + 4 * hold)).max { magnitude[$0] < magnitude[$1] }!

        var location = Double(peak)
        if peak > 0, peak < count - 1 {
            let y0 = Double(corr[peak - 1]), y1 = Double(corr[peak]), y2 = Double(corr[peak + 1])
            let denom = y0 - 2 * y1 + y2
            let delta = abs(denom) > 1e-12 ? 0.5 * (y0 - y2) / denom : 0
            if abs(delta) < 1 { location += delta }
        }
        let median = magnitude.sorted()[count / 2]
        return (location / sampleRate, Double(globalMax / max(median, 1e-12)))
    }
}
