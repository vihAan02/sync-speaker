import Foundation

/// Assigns absolute frame indices and smooth presentation times to captured blocks.
///
/// Capture callbacks report jittery host times; a sliding least-squares fit of host time against
/// frame index recovers the capture device's true rate relative to the host clock. Gaps (dropped
/// blocks, stalls) advance the frame index so the timeline stays aligned with wall time.
struct StreamTimestamper {
    private static let window = 1_000
    private static let gapThresholdNs = 0.02 * 1e9

    private let nominalNsPerFrame: Double
    private var entries: [(index: Int64, hostNs: Int64)] = []
    private var nextIndex: Int64 = 0
    private var fit: (originIndex: Int64, originNs: Int64, intercept: Double, slope: Double)?

    init(sampleRate: Double) {
        nominalNsPerFrame = 1e9 / sampleRate
    }

    var nsPerFrame: Double { fit?.slope ?? nominalNsPerFrame }

    /// Registers a captured block and returns the frame index of its first frame.
    mutating func place(hostNs: Int64, frames: Int) -> Int64 {
        var index = nextIndex
        if !entries.isEmpty {
            let late = Double(hostNs - presentationNs(for: index))
            if late > Self.gapThresholdNs {
                index += Int64((late / nsPerFrame).rounded())
            } else if late < -Self.gapThresholdNs * 10 {
                // Host time went backwards by a lot: capture restarted. Start a fresh fit.
                entries.removeAll()
            }
        }
        entries.append((index, hostNs))
        if entries.count > Self.window { entries.removeFirst() }
        nextIndex = index + Int64(frames)
        refit()
        return index
    }

    /// Fitted host time (ns) of `index`.
    func presentationNs(for index: Int64) -> Int64 {
        guard let fit else { return 0 }
        return fit.originNs + Int64((fit.intercept + fit.slope * Double(index - fit.originIndex)).rounded())
    }

    private mutating func refit() {
        let first = entries[0]
        let n = Double(entries.count)
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for e in entries {
            let x = Double(e.index - first.index)
            let y = Double(e.hostNs - first.hostNs)
            sx += x
            sy += y
            sxx += x * x
            sxy += x * y
        }
        let denom = n * sxx - sx * sx
        var slope = nominalNsPerFrame
        if entries.count >= 16, denom > 0 {
            let limit = nominalNsPerFrame * 1e-3 // ±1000 ppm
            slope = min(max((n * sxy - sx * sy) / denom, nominalNsPerFrame - limit), nominalNsPerFrame + limit)
        }
        fit = (first.index, first.hostNs, (sy - slope * sx) / n, slope)
    }
}

/// Re-slices captured blocks into 480-frame chunks (10 ms at 48 kHz) with contiguous frame indices.
struct StreamChunker {
    private let channels: Int
    private var pending: [Float] = []
    private var pendingStart: Int64 = 0

    init(channels: Int = 2) {
        self.channels = channels
    }

    mutating func append(frameIndex: Int64, samples: UnsafeBufferPointer<Float>, emit: (Int64, UnsafeBufferPointer<Float>) -> Void) {
        let samplesPerChunk = 480 * channels
        if frameIndex != pendingStart + Int64(pending.count / channels) { flush(emit) }
        if pending.isEmpty { pendingStart = frameIndex }
        var rest = samples[...]
        while !rest.isEmpty {
            let take = rest.prefix(samplesPerChunk - pending.count)
            pending.append(contentsOf: take)
            rest = rest.dropFirst(take.count)
            if pending.count == samplesPerChunk { flush(emit) }
        }
    }

    private mutating func flush(_ emit: (Int64, UnsafeBufferPointer<Float>) -> Void) {
        guard !pending.isEmpty else { return }
        pending.withUnsafeBufferPointer { emit(pendingStart, $0) }
        pendingStart += Int64(pending.count / channels)
        pending.removeAll(keepingCapacity: true)
    }
}
