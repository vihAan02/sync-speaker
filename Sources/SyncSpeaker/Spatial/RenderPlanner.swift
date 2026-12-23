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
    struct Target: Equatable {
        var role: SpeakerRole
        var delaySeconds = 0.0
        var gain = 1.0
    }

    var targets: [SpeakerID: Target] = [:]
    var head: Vec2?
    var facing: Vec2?
}

/// Decides which speaker plays which part, and lines them up for the listener.
///
/// Speakers without a role picked by the user get one from a layout that depends on how many there are: a stereo pair,
/// then surround up to 7.1. Once the listener's position is known, roles follow where each speaker is around them, and
/// nearer speakers are delayed and turned down (1/r) so everything reaches the listener's head together and equally loud.
struct RenderPlanner {
    struct Speaker {
        var id: SpeakerID
        var kind: SpeakerKind
        /// Picked by the user; nil leaves it to the layout.
        var role: SpeakerRole?
        var position: Vec2?
    }

    /// The phone is held this far in front of the face when not locked.
    private static let handHeldOffset = 0.35
    private static let minGain = 0.5 // -6 dB
    /// Lateral separation (difference of sin(azimuth)) below which a stereo pair plays mono, and above
    /// which it returns to stereo.
    private static let monoEnter = 0.20
    private static let monoExit = 0.30
    /// Another arrangement has to fit this much better (squared radians) before surround speakers swap roles.
    private static let swapMargin = 0.3

    /// Roles last given out by position, for hysteresis.
    private var seated: [SpeakerID: SpeakerRole] = [:]
    private var filterX = OneEuroFilter()
    private var filterZ = OneEuroFilter()

    mutating func resetSmoothing() {
        filterX = OneEuroFilter()
        filterZ = OneEuroFilter()
    }

    /// - Parameters:
    ///   - speakers: in the order they get roles while the listener's position is unknown.
    ///   - phone: raw phone position, or nil if the listener is unknown.
    ///   - forward: phone's horizontal facing vector, or nil to assume facing the middle of the speakers.
    ///   - locked: the phone is resting at the listening spot rather than held in front of the face.
    ///   - time: seconds, monotonic, for smoothing.
    mutating func plan(speakers: [Speaker], phone: Vec2?, forward: Vec2?, locked: Bool, time: Double) -> RenderPlan {
        var plan = RenderPlan()
        let positions = speakers.compactMap(\.position)
        if let phone, positions.count > 1 {
            var head = Vec2(x: filterX.filter(phone.x, time: time), z: filterZ.filter(phone.z, time: time))
            let forward = forward?.normalized
            // The user stands behind the phone they are holding.
            if !locked, let forward { head = head - forward * Self.handHeldOffset }
            let middle = positions.reduce(Vec2(x: 0, z: 0), +) * (1 / Double(positions.count))
            plan.head = head
            plan.facing = forward ?? (middle - head).normalized ?? Vec2(x: 0, z: -1)
        }
        let roles = assignRoles(speakers, head: plan.head, facing: plan.facing)
        let distances = plan.head.map { head in
            speakers.map { $0.position.map { max(($0 - head).length, 0.05) } }
        }
        let far = distances?.compactMap { $0 }.max()
        for (index, speaker) in speakers.enumerated() {
            var target = RenderPlan.Target(role: roles[speaker.id] ?? .stereo)
            if let far, let r = distances?[index] {
                target.delaySeconds = (far - r) / SyncConstants.speedOfSound
                target.gain = max(Self.minGain, r / far)
            }
            plan.targets[speaker.id] = target
        }
        return plan
    }

    // MARK: Roles

    private static let surround: [SpeakerRole] = [.left, .right, .center, .sideLeft, .sideRight, .backLeft, .backRight]

    /// The roles for `count` speakers. With a TV or soundbar as the main speaker, the others go around the listener, and
    /// a single one plays effects.
    static func layout(count: Int, withMain: Bool) -> [SpeakerRole] {
        let seats: [SpeakerRole] = switch (withMain, count) {
        case (_, ...0): []
        case (true, 1): [.effects]
        case (true, 2): [.sideLeft, .sideRight]
        case (true, 3): [.sideLeft, .sideRight, .effects]
        case (true, 4): [.sideLeft, .sideRight, .backLeft, .backRight]
        case (true, 5): [.sideLeft, .sideRight, .backLeft, .backRight, .center]
        case (false, 1): [.stereo]
        case (false, 2): [.left, .right]
        case (false, 3): [.left, .right, .center]
        case (false, 4): [.left, .right, .sideLeft, .sideRight]
        case (false, 5): [.left, .right, .center, .sideLeft, .sideRight]
        case (_, 6): [.left, .right, .sideLeft, .sideRight, .backLeft, .backRight]
        case (_, 7): surround
        default: surround + [.subwoofer]
        }
        return seats + Array(repeating: .stereo, count: max(0, count - seats.count))
    }

    private mutating func assignRoles(_ speakers: [Speaker], head: Vec2?, facing: Vec2?) -> [SpeakerID: SpeakerRole] {
        var roles: [SpeakerID: SpeakerRole] = [:]
        for speaker in speakers { roles[speaker.id] = speaker.role }
        // A TV or soundbar is the main speaker, unless it is the only thing there is to arrange.
        let screens = speakers.filter { $0.role == nil && ($0.kind == .tv || $0.kind == .speaker) }
        for speaker in screens { roles[speaker.id] = .stereo }
        let open = speakers.filter { roles[$0.id] == nil }
        // Speakers the user placed by hand take their seat out of the layout.
        let picked = speakers.compactMap(\.role).filter { Self.surround.contains($0) }
        let hasMain = !screens.isEmpty || speakers.contains { $0.role == .stereo || $0.role == .mono }
        var seats = Self.layout(count: open.count + picked.count, withMain: hasMain)
        for role in picked { seats.remove(at: seats.firstIndex(of: role) ?? seats.count - 1) }

        // Speakers the user placed in the room get their roles by direction, the others what is left.
        let placed = open.compactMap { speaker in speaker.position.map { (id: speaker.id, position: $0) } }
        if let head, let facing, placed.count > 1 {
            let others = open.filter { $0.position == nil }.map(\.id)
            seated = seat(placed.map { ($0.id, $0.position - head) }, in: Array(seats.prefix(placed.count)), facing: facing)
                .merging(zip(others, seats.dropFirst(placed.count))) { $1 }
        } else {
            seated = Dictionary(uniqueKeysWithValues: zip(open.map(\.id), seats))
        }
        return roles.merging(seated) { $1 }
    }

    /// Gives each speaker the role that matches its direction from the listener. `speakers` are (id, vector from the head).
    private func seat(_ speakers: [(id: SpeakerID, vector: Vec2)], in seats: [SpeakerRole],
                      facing: Vec2) -> [SpeakerID: SpeakerRole] {
        if seats == [.left, .right] { return seatPair(speakers, facing: facing) }

        // Roles without a direction (effects, subwoofer) go to the speakers that joined last.
        let placed = seats.filter { $0.azimuth != nil }
        var result = Dictionary(uniqueKeysWithValues: zip(speakers.dropFirst(placed.count).map(\.id), seats.filter { $0.azimuth == nil }))
        func azimuth(_ v: Vec2) -> Double { atan2(v.dot(facing.right), v.dot(facing)) }
        func misfit(_ v: Vec2, _ role: SpeakerRole) -> Double {
            let error = remainder(azimuth(v) - role.azimuth!, 2 * .pi)
            return error * error
        }
        // Going around the listener, speakers and roles come in the same order: only the starting point is open.
        let around = speakers.prefix(placed.count).sorted { azimuth($0.vector) < azimuth($1.vector) }
        let ordered = placed.sorted { $0.azimuth! < $1.azimuth! }
        let options = ordered.indices.map { shift in
            around.enumerated().map { (id: $1.id, vector: $1.vector, role: ordered[($0 + shift) % ordered.count]) }
        }
        let costs = options.map { $0.reduce(0) { $0 + misfit($1.vector, $1.role) } }
        guard let best = costs.indices.min(by: { costs[$0] < costs[$1] }) else { return result }
        var choice = options[best]
        let current = around.map { (id: $0.id, vector: $0.vector, role: seated[$0.id]) }
        if Set(current.compactMap(\.role)) == Set(placed),
           current.reduce(0, { $0 + misfit($1.vector, $1.role!) }) < costs[best] + Self.swapMargin {
            choice = current.map { ($0.id, $0.vector, $0.role!) }
        }
        for speaker in choice { result[speaker.id] = speaker.role }
        return result
    }

    /// A stereo pair: whichever speaker is on the listener's left plays left. Both play mono when they are in
    /// about the same direction.
    private func seatPair(_ speakers: [(id: SpeakerID, vector: Vec2)], facing: Vec2) -> [SpeakerID: SpeakerRole] {
        // sin(azimuth): +1 hard right, -1 hard left, 0 straight ahead or behind.
        let lateral = speakers.map { $0.vector.dot(facing.right) / max($0.vector.length, 0.05) }
        let separation = lateral[1] - lateral[0] // > 0 when the second is right of the first
        let wasMono = seated[speakers[0].id] == .mono
        let stereo = wasMono ? abs(separation) > Self.monoExit : abs(separation) >= Self.monoEnter
        let roles: [SpeakerRole] = !stereo ? [.mono, .mono] : separation > 0 ? [.left, .right] : [.right, .left]
        return Dictionary(uniqueKeysWithValues: zip(speakers.map(\.id), roles))
    }

    /// Where to draw a speaker that hasn't been placed in the room: around a listener who faces -z, with the front
    /// pair `spacing` apart on the x axis.
    static func assumedPosition(of role: SpeakerRole, spacing: Double) -> Vec2 {
        let ear = Vec2(x: 0, z: spacing * 0.75.squareRoot())
        let angle = role.azimuth ?? (role == .subwoofer ? 0.25 : 0)
        let radius = role == .effects || role == .band ? spacing * 0.4 : spacing
        return ear + Vec2(x: sin(angle), z: -cos(angle)) * radius
    }
}

private extension SpeakerRole {
    /// Where the role belongs around the listener, clockwise from straight ahead (radians).
    var azimuth: Double? {
        let degrees: Double? = switch self {
        case .left: -30
        case .right: 30
        case .center: 0
        case .sideLeft: -100
        case .sideRight: 100
        case .backLeft: -145
        case .backRight: 145
        case .stereo, .mono, .subwoofer, .effects, .band: nil
        }
        return degrees.map { $0 * .pi / 180 }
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
