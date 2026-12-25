import Foundation

enum HostClock {
    /// Monotonic nanoseconds on the same timebase as Core Audio host time.
    static func nowNs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }

    /// Nanoseconds for a Core Audio host time.
    static func ns(hostTime: UInt64) -> Int64 {
        Int64(hostTime * UInt64(timebase.numer) / UInt64(timebase.denom))
    }

    private static let timebase = {
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        return info
    }()
}

/// Maps local host time to cluster (leader) time: `cluster = clusterRef + (local - localRef) * rate`.
struct ClockMap: Equatable {
    var localRefNs: Int64
    var clusterRefNs: Int64
    var rate: Double

    func toCluster(_ localNs: Int64) -> Int64 {
        clusterRefNs + Int64((Double(localNs - localRefNs) * rate).rounded())
    }

    func toLocal(_ clusterNs: Int64) -> Int64 {
        localRefNs + Int64((Double(clusterNs - clusterRefNs) / rate).rounded())
    }
}

/// NTP-style offset estimator tuned for Wi-Fi.
///
/// Every `blockSize` exchanges, the one with the smallest round trip becomes a "good" sample (its path
/// asymmetry is the least polluted by queueing). Offset and skew come from a round-trip-weighted
/// least-squares line through the last `historySize` good samples, after rejecting outliers.
///
/// It starts over when the map is wrong beyond doubt: a clock stands still while its Mac sleeps.
struct ClockEstimator {
    struct Exchange {
        var t1: Int64, t2: Int64, t3: Int64, t4: Int64

        /// Remote minus local, in ns.
        var offset: Double { (Double(t2 - t1) + Double(t3 - t4)) / 2 }
        var roundTrip: Int64 { (t4 - t1) - (t3 - t2) }
        var localMidpoint: Int64 { t1 + (t4 - t1) / 2 }
    }

    struct GoodSample {
        var local: Int64
        var offset: Double
        var roundTrip: Int64
    }

    static let blockSize = 16
    private static let firstBlockSize = 4
    static let historySize = 96
    private var block: [Exchange] = []
    private var good: [GoodSample] = []
    /// The latest exchanges, if none of them fits the map.
    private var misfits: [Exchange] = []
    private(set) var map: ClockMap?
    private(set) var stats = ClockStats()

    /// Adds one exchange. Returns true when the map was updated.
    @discardableResult
    mutating func add(_ exchange: Exchange) -> Bool {
        guard exchange.roundTrip >= 0 else { return false }
        if let map, !Self.fits(exchange, map) {
            misfits.append(exchange)
            guard misfits.count == Self.firstBlockSize else { return false }
            let latest = misfits
            self = ClockEstimator()
            latest.forEach { add($0) }
            return true
        }
        misfits.removeAll()
        block.append(exchange)
        // Bootstrap quickly: until we have a few good samples, promote smaller blocks.
        let needed = good.count < 4 ? Self.firstBlockSize : Self.blockSize
        guard block.count >= needed else { return false }
        let best = block.min { $0.roundTrip < $1.roundTrip }!
        block.removeAll(keepingCapacity: true)
        good.append(GoodSample(local: best.localMidpoint, offset: best.offset, roundTrip: best.roundTrip))
        if good.count > Self.historySize { good.removeFirst() }
        refit()
        return true
    }

    /// The two directions of an exchange can take different times, but its offset is never off by more than half the
    /// round trip. Allows 1 ms for the map itself.
    private static func fits(_ exchange: Exchange, _ map: ClockMap) -> Bool {
        let expected = Double(map.toCluster(exchange.localMidpoint) - exchange.localMidpoint)
        return abs(exchange.offset - expected) <= Double(exchange.roundTrip) / 2 + 1_000_000
    }

    private mutating func refit() {
        var samples = good
        var fit = Self.lineFit(samples)
        if samples.count >= 8 {
            // One pass of residual-based outlier rejection.
            let residuals = samples.map { abs($0.offset - fit.value(at: $0.local)) }
            let mad = Self.median(residuals)
            let kept = zip(samples, residuals).filter { $0.1 <= max(3 * mad, 50_000) }.map(\.0)
            if kept.count >= 4 {
                samples = kept
                fit = Self.lineFit(samples)
            }
        }

        let refLocal = good.last!.local
        let offsetAtRef = fit.value(at: refLocal)
        map = ClockMap(
            localRefNs: refLocal,
            clusterRefNs: refLocal + Int64(offsetAtRef.rounded()),
            rate: 1 + fit.slope
        )
        let residuals = samples.map { $0.offset - fit.value(at: $0.local) }
        let rms = sqrt(residuals.reduce(0) { $0 + $1 * $1 } / Double(max(1, residuals.count)))
        stats = ClockStats(
            offsetMs: offsetAtRef / 1e6,
            jitterMs: rms / 1e6,
            rttMs: Double(samples.map(\.roundTrip).min() ?? 0) / 1e6,
            skewPpm: fit.slope * 1e6,
            samples: good.count
        )
    }

    struct Line {
        var originLocal: Int64
        var intercept: Double
        var slope: Double

        func value(at local: Int64) -> Double {
            intercept + slope * Double(local - originLocal)
        }
    }

    /// Weighted least squares. A sample's worst-case path asymmetry is bounded by its round trip, so
    /// samples near the minimum round trip get most of the weight. Slow ones still count: they are all there is
    /// when the network has become slower for good.
    static func lineFit(_ samples: [GoodSample]) -> Line {
        let origin = samples.first!.local
        let minRTT = Double(samples.map(\.roundTrip).min()!)
        let weights = samples.map { s -> Double in
            let excess = Double(s.roundTrip) - minRTT + 200_000
            return 1 / (excess * excess)
        }
        let sw = weights.reduce(0, +)
        guard samples.count >= 4 else {
            // Too few points for a stable slope: offset only.
            let mean = zip(samples, weights).reduce(0) { $0 + $1.0.offset * $1.1 } / sw
            return Line(originLocal: origin, intercept: mean, slope: 0)
        }
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for (s, w) in zip(samples, weights) {
            let x = Double(s.local - origin)
            sx += w * x
            sy += w * s.offset
            sxx += w * x * x
            sxy += w * x * s.offset
        }
        let denom = sw * sxx - sx * sx
        guard denom > 0 else { return Line(originLocal: origin, intercept: sy / sw, slope: 0) }
        var slope = (sw * sxy - sx * sy) / denom
        // Crystal oscillators stay well inside ±500 ppm; anything else is noise.
        slope = max(-500e-6, min(500e-6, slope))
        let intercept = (sy - slope * sx) / sw
        return Line(originLocal: origin, intercept: intercept, slope: slope)
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }
}
