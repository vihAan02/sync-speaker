import Foundation

extension Vec2 {
    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x + b.x, z: a.z + b.z) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x - b.x, z: a.z - b.z) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(x: a.x * s, z: a.z * s) }
    func dot(_ o: Vec2) -> Double { x * o.x + z * o.z }
    var length: Double { (x * x + z * z).squareRoot() }
    var normalized: Vec2? { length > 1e-9 ? self * (1 / length) : nil }
    /// Right-hand vector for a Y-up world: forward (0,-1) → right (1,0).
    var right: Vec2 { Vec2(x: -z, z: x) }
}

struct RenderPlan {
    var speakers: [SpeakerRender]
    var head: Vec2?
    var facing: Vec2?
}

/// Sweet-spot-follow planner for a pair of speakers.
///
/// Delays the nearer speaker and attenuates the nearer one (1/r) so both wavefronts reach the listener's
/// head together at equal level, and routes left/right by which speaker is on the listener's left.
struct RenderPlanner {
    /// The phone is held this far in front of the face when not locked.
    private static let handHeldOffset = 0.35
    private static let minGain = 0.5 // -6 dB
    /// Lateral separation (difference of sin(azimuth)) below which both speakers play mono, and above
    /// which they return to stereo.
    private static let monoEnter = 0.20
    private static let monoExit = 0.30

    /// The speaker that gets the left channel, or nil while both play mono.
    private var leftSpeaker: Int? = 0
    private var filterX = OneEuroFilter()
    private var filterZ = OneEuroFilter()

    mutating func resetSmoothing() {
        filterX = OneEuroFilter()
        filterZ = OneEuroFilter()
    }

    /// - Parameters:
    ///   - speakers: exactly two speaker positions; index 0 is the default left speaker.
    ///   - phone: raw phone position, or nil if the listener is unknown.
    ///   - forward: phone's horizontal facing vector, or nil to assume facing the speakers' midpoint.
    ///   - locked: the phone is resting at the listening spot rather than held in front of the face.
    ///   - time: seconds, monotonic, for smoothing.
    mutating func plan(speakers: [Vec2], phone: Vec2?, forward: Vec2?, locked: Bool, time: Double) -> RenderPlan {
        guard let phone else {
            return RenderPlan(speakers: speakers.indices.map { SpeakerRender(channel: channel(of: $0)) })
        }
        var head = Vec2(x: filterX.filter(phone.x, time: time), z: filterZ.filter(phone.z, time: time))
        let forward = forward?.normalized
        // The user stands behind the phone they are holding.
        if !locked, let forward { head = head - forward * Self.handHeldOffset }
        let midpoint = (speakers[0] + speakers[1]) * 0.5
        let facing = forward ?? (midpoint - head).normalized ?? Vec2(x: 0, z: -1)

        let vectors = speakers.map { $0 - head }
        let distances = vectors.map { max($0.length, 0.05) }
        let far = distances.max()!

        // sin(azimuth): +1 hard right, -1 hard left, 0 straight ahead or behind.
        let lateral = zip(vectors, distances).map { $0.dot(facing.right) / $1 }
        let separation = lateral[1] - lateral[0] // > 0 when speaker 1 is right of speaker 0
        let stereo = leftSpeaker == nil ? abs(separation) > Self.monoExit : abs(separation) >= Self.monoEnter
        leftSpeaker = stereo ? (separation > 0 ? 0 : 1) : nil

        let renders = distances.enumerated().map { index, r in
            SpeakerRender(delaySeconds: (far - r) / SyncConstants.speedOfSound, gain: max(Self.minGain, r / far),
                          channel: channel(of: index))
        }
        return RenderPlan(speakers: renders, head: head, facing: facing)
    }

    private func channel(of speaker: Int) -> SpeakerRender.Channel {
        leftSpeaker.map { $0 == speaker ? .left : .right } ?? .mono
    }
}

/// One-euro filter (Casiez et al.): heavy smoothing when still, low lag when moving.
struct OneEuroFilter {
    private static let minCutoff = 0.5
    private static let beta = 0.8
    private static let derivativeCutoff = 1.0
    private var last: (x: Double, time: Double)?
    private var dx = 0.0

    mutating func filter(_ value: Double, time: Double) -> Double {
        guard let prev = last, time > prev.time else {
            last = (value, time)
            return value
        }
        let dt = time - prev.time
        dx += Self.alpha(cutoff: Self.derivativeCutoff, dt: dt) * ((value - prev.x) / dt - dx)
        let next = prev.x + Self.alpha(cutoff: Self.minCutoff + Self.beta * abs(dx), dt: dt) * (value - prev.x)
        last = (next, time)
        return next
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        1 / (1 + 1 / (2 * Double.pi * cutoff) / dt)
    }
}
