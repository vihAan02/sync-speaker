import Accelerate
import Foundation

/// Finds out how late one speaker plays compared with another. The reference speaker chirps upwards, the other one
/// downwards, and microphones time both.
enum Calibration {
    /// The second chirp comes this long after the first.
    static let staggerSeconds = 0.25

    /// Two microphones, one next to each speaker. Each measures `x = arrival(other) - arrival(reference)`. Emission
    /// latencies ℓ and each microphone's recording clock cancel:
    ///
    ///     xRef = stagger + (ℓother − ℓref) + D        xOther = stagger + (ℓother − ℓref) − D
    ///
    /// where D is the acoustic travel time between the two.
    static func solve(xReference: Double, xOther: Double) -> (distanceMeters: Double, lateBySeconds: Double) {
        (max(0, (xReference - xOther) / 2) * SyncConstants.speedOfSound, (xReference + xOther) / 2 - staggerSeconds)
    }

    /// One microphone. The other speaker's sound travels `extraMeters` further than the reference's to reach it.
    static func solve(x: Double, extraMeters: Double) -> Double {
        x - staggerSeconds - extraMeters / SyncConstants.speedOfSound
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
    typealias Hit = (time: Double, snr: Double, peak: Float)

    /// Finds both calibration chirps. Each also stirs the other's filter a little, which can drown out a much quieter one
    /// from across the room, or stand in for one that isn't there. So the quieter chirp is searched away from the louder.
    static func detectPair(in recording: [Float], sampleRate: Double) -> (up: Hit, down: Hit)? {
        guard var up = detect(up: true, in: recording, sampleRate: sampleRate),
              var down = detect(up: false, in: recording, sampleRate: sampleRate) else { return nil }
        let upIsLouder = up.peak > down.peak
        let louder = upIsLouder ? up.time : down.time
        guard let quieter = detect(up: !upIsLouder, in: recording, sampleRate: sampleRate, ignoring: (louder - 0.06)...(louder + 0.1))
        else { return nil }
        if upIsLouder { down = quieter } else { up = quieter }
        return (up, down)
    }

    /// Finds the earliest strong arrival of a chirp: its start in seconds from the start of the recording,
    /// and its peak over the median absolute correlation.
    ///
    /// Reflections can exceed the direct path, so this takes the first envelope peak within 6 dB of the
    /// global maximum rather than the maximum itself.
    static func detect(up: Bool, in recording: [Float], sampleRate: Double, ignoring: ClosedRange<Double>? = nil) -> Hit? {
        let template = Chirp.samples(up: up, sampleRate: sampleRate)
        guard recording.count > template.count, template.count > 4 else { return nil }
        let count = recording.count - template.count + 1
        var corr = [Float](repeating: 0, count: count)
        vDSP_conv(recording, 1, template, 1, &corr, 1, vDSP_Length(count), vDSP_Length(template.count))

        // Short max-hold turns the carrier-rate oscillation into an envelope.
        let magnitude = corr.map(abs)
        let hold = max(1, Int(sampleRate / 4_000))
        var envelope = (0..<count).map { magnitude[max(0, $0 - hold)...min(count - 1, $0 + hold)].max()! }
        if let ignoring {
            for i in (0..<count) where ignoring.contains(Double(i) / sampleRate) { envelope[i] = 0 }
        }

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
        return (location / sampleRate, Double(globalMax / max(median, 1e-12)), globalMax)
    }
}
