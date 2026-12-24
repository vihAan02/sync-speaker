import Foundation
import Testing
@testable import SyncSpeaker

private extension Vec2 {
    init(_ x: Double, _ z: Double) { self.init(x: x, z: z) }
}

private extension RenderPlan {
    /// In letter order.
    var ordered: [Target] { targets.sorted { $0.key < $1.key }.map(\.value) }
    var roles: [SpeakerRole] { ordered.map(\.role) }
}

private func speakers(_ positions: [Vec2?], kinds: [SpeakerKind] = [], roles: [SpeakerRole?] = []) -> [RenderPlanner.Speaker] {
    positions.enumerated().map { index, position in
        RenderPlanner.Speaker(id: SpeakerID.all[index], kind: index < kinds.count ? kinds[index] : .mac,
                              role: index < roles.count ? roles[index] : nil, position: position)
    }
}

/// Two Macs that play as a stereo pair.
@Suite struct RenderPlannerTests {
    // Speakers 2 m apart on the x axis; the listener sits at z > 0 facing -z toward them.
    let positions = [Vec2(-1, 0), Vec2(1, 0)]

    func plan(_ planner: inout RenderPlanner, phone: Vec2?, forward: Vec2? = nil, locked: Bool = true,
              time: Double = 0) -> RenderPlan {
        planner.plan(speakers: speakers(positions), phone: phone, forward: forward, locked: locked, time: time)
    }

    @Test func centeredListenerIsNeutral() {
        var planner = RenderPlanner()
        let p = plan(&planner, phone: Vec2(0, 2)).ordered
        #expect(abs(p[0].delaySeconds) < 1e-9 && abs(p[1].delaySeconds) < 1e-9)
        #expect(p[0].gain == 1 && p[1].gain == 1)
        #expect(p.map(\.role) == [.left, .right])
    }

    @Test func offCenterListenerAlignsArrivals() {
        var planner = RenderPlanner()
        let p = plan(&planner, phone: Vec2(-0.8, 1.5))
        let head = p.head!, a = p.ordered[0], b = p.ordered[1]
        let rA = (positions[0] - head).length, rB = (positions[1] - head).length
        // Arrival = travel + delay must match for both speakers.
        #expect(abs(rA / 343 + a.delaySeconds - rB / 343 - b.delaySeconds) < 1e-9)
        #expect(a.delaySeconds > 0 && b.delaySeconds == 0)
        #expect(a.gain < 1 && b.gain == 1)
        #expect(abs(a.gain - rA / rB) < 1e-9)
    }

    @Test func handHeldPhoneOffsetsHeadBehindPhone() {
        var planner = RenderPlanner()
        let p = plan(&planner, phone: Vec2(0, 2), forward: Vec2(0, -1), locked: false)
        #expect(abs(p.head!.z - 2.35) < 1e-9)
    }

    @Test func turningAroundSwapsChannels() {
        var planner = RenderPlanner()
        #expect(plan(&planner, phone: Vec2(0, 2), forward: Vec2(0, -1), time: 0).roles == [.left, .right])
        #expect(plan(&planner, phone: Vec2(0, 2), forward: Vec2(0, 1), time: 0.1).roles == [.right, .left])
    }

    @Test func standingOnSpeakerAxisGoesMonoWithHysteresis() {
        var planner = RenderPlanner()
        // Far down the x axis, both speakers appear in the same direction.
        #expect(plan(&planner, phone: Vec2(6, 0.2), time: 0).roles == [.mono, .mono])
        // Slightly off-axis stays mono until the exit threshold is crossed.
        #expect(plan(&planner, phone: Vec2(6, 1.2), time: 5).roles == [.mono, .mono])
        #expect(plan(&planner, phone: Vec2(0, 2), time: 10).roles == [.left, .right])
    }

    @Test func noListenerKeepsNeutralRouting() {
        var planner = RenderPlanner()
        let p = plan(&planner, phone: nil)
        #expect(p.ordered.map(\.delaySeconds) == [0, 0])
        #expect(p.roles == [.left, .right])
    }

    @Test func oneEuroSmoothsJitterButFollowsMotion() {
        var filter = OneEuroFilter()
        var t = 0.0
        var out = 0.0
        for i in 0..<200 {
            out = filter.filter(i % 2 == 0 ? 0.02 : -0.02, time: t)
            t += 1 / 30
        }
        #expect(abs(out) < 0.01)
        for _ in 0..<60 {
            out = filter.filter(1.0, time: t)
            t += 1 / 30
        }
        #expect(out > 0.95)
    }
}

/// More speakers than two, and speakers of different kinds.
@Suite struct SpeakerLayoutTests {
    func roles(_ speakers: [RenderPlanner.Speaker]) -> [SpeakerRole] {
        var planner = RenderPlanner()
        return planner.plan(speakers: speakers, phone: nil, forward: nil, locked: false, time: 0).roles
    }

    @Test func sevenMacsMakeSevenChannels() {
        #expect(roles(speakers([nil])) == [.stereo])
        #expect(roles(speakers([nil, nil, nil])) == [.left, .right, .center])
        #expect(roles(speakers(Array(repeating: nil, count: 7)))
            == [.left, .right, .center, .sideLeft, .sideRight, .backLeft, .backRight])
        for count in 1...12 {
            let all = roles(speakers(Array(repeating: nil, count: count)))
            #expect(all.count == count)
            let seats = all.filter { $0 != .stereo }
            #expect(Set(seats).count == seats.count, "no two speakers share a channel")
        }
    }

    @Test func aTVIsTheMainSpeakerAndTheMacPlaysEffects() {
        #expect(roles(speakers([nil, nil], kinds: [.tv, .mac])) == [.stereo, .effects])
        #expect(roles(speakers([nil, nil], kinds: [.mac, .tv])) == [.effects, .stereo])
        #expect(roles(speakers([nil, nil, nil], kinds: [.mac, .speaker, .phone])) == [.sideLeft, .stereo, .sideRight])
    }

    @Test func pickedRolesLeaveTheRestToTheOthers() {
        #expect(roles(speakers([nil, nil], roles: [.right])) == [.right, .left])
        #expect(roles(speakers([nil, nil, nil], roles: [nil, .subwoofer])) == [.left, .subwoofer, .right])
        #expect(roles(speakers([nil, nil], kinds: [.tv, .mac], roles: [nil, .band])) == [.stereo, .band])
        // Someone who gives two speakers the same channel gets that.
        #expect(roles(speakers([nil, nil, nil], roles: [.left, .left])).prefix(2) == [.left, .left])
    }

    /// A phone in the listener's hand has no place in the room; the Macs that do still follow the listener.
    @Test func speakersWithoutAPlaceTakeWhatIsLeft() {
        var planner = RenderPlanner()
        let all = speakers([Vec2(1, 0), nil, Vec2(-1, 0)])
        #expect(planner.plan(speakers: all, phone: Vec2(0, 2), forward: Vec2(0, -1), locked: true, time: 0).roles == [.right, .center, .left])
        #expect(planner.plan(speakers: all, phone: Vec2(0, -2), forward: Vec2(0, 1), locked: true, time: 1).roles == [.left, .center, .right])
    }

    /// Seven speakers around the listener, joined in a random order: each plays the channel for where it stands.
    @Test func rolesFollowWhereSpeakersStand() {
        let angles: [(SpeakerRole, Double)] = [(.backLeft, -150), (.center, 5), (.right, 25), (.sideRight, 90), (.left, -35),
                                               (.sideLeft, -95), (.backRight, 140)]
        func ring(turnedBy turn: Double) -> [Vec2] {
            angles.map { Vec2(2 * sin(($0.1 + turn) * .pi / 180), -2 * cos(($0.1 + turn) * .pi / 180)) }
        }
        var planner = RenderPlanner()
        func plan(_ positions: [Vec2], facing: Vec2, time: Double) -> RenderPlan {
            planner.plan(speakers: speakers(positions), phone: Vec2(0, 0), forward: facing, locked: true, time: time)
        }
        #expect(plan(ring(turnedBy: 0), facing: Vec2(0, -1), time: 0).roles == angles.map(\.0))
        // Facing the back: everything turns with the listener, and nobody's channel is lost.
        let behind = plan(ring(turnedBy: 0), facing: Vec2(0, 1), time: 1).roles
        #expect(behind != angles.map(\.0) && Set(behind) == Set(angles.map(\.0)))
        #expect(plan(ring(turnedBy: 0), facing: Vec2(0, -1), time: 2).roles == angles.map(\.0))
        // Turning the head a little changes nothing.
        #expect(plan(ring(turnedBy: 0), facing: Vec2(0.2, -1), time: 3).roles == angles.map(\.0))
    }

    @Test func everyArrivalLinesUp() {
        var planner = RenderPlanner()
        let positions = [Vec2(-1, 0), Vec2(1, 0.3), Vec2(0, -0.5), Vec2(-2, 2), Vec2(2, 3)]
        let p = planner.plan(speakers: speakers(positions + [nil]), phone: Vec2(0.4, 1.5), forward: Vec2(0, -1), locked: true, time: 0)
        let arrivals = zip(positions, p.ordered).map { ($0 - p.head!).length / 343 + $1.delaySeconds }
        #expect(arrivals.allSatisfy { abs($0 - arrivals[0]) < 1e-9 })
        #expect(p.ordered[5].delaySeconds == 0 && p.ordered[5].gain == 1, "a speaker nobody placed is left alone")
    }
}

@Suite struct SurroundMixTests {
    /// Whatever speakers there are, all of a 7.1 film is heard, without clipping.
    @Test func nothingIsLostFromSurroundSound() {
        for count in 1...9 {
            for withMain in [false, true] {
                let roles = Set(RenderPlanner.layout(count: count, withMain: withMain) + (withMain ? [.stereo] : []))
                let renders = roles.map { SurroundMix.render($0, among: roles, channels: 8, band: []) }
                for channel in 0..<8 where !(channel == 3) {
                    let heard = renders.filter { $0.punch == 0 }.contains { $0.mix[0][channel] + $0.mix[1][channel] > 0 }
                    #expect(heard, "channel \(channel) with \(roles)")
                }
                #expect(renders.flatMap(\.mix).allSatisfy { $0.reduce(0, +) <= 1.0001 })
            }
        }
    }

    @Test func voicesStayOutOfEffects() {
        let effects = SurroundMix.render(.effects, among: [.stereo, .effects], channels: 8, band: [])
        #expect(effects.mix.allSatisfy { $0[2] == 0 })
    }

    @Test func maskCoversWhatIsPlayed() {
        let roles: Set<SpeakerRole> = [.left, .right, .center, .sideLeft, .sideRight]
        #expect(SurroundMix.channelMask([SurroundMix.render(.center, among: roles, channels: 8, band: [])]) == 0b0000_0100)
        #expect(SurroundMix.channelMask([SurroundMix.render(.sideLeft, among: roles, channels: 8, band: [])]) == 0b0101_0000)
        #expect(SurroundMix.channelMask([]) == 0)
    }

    @Test func surroundsStayQuietForCenteredSound() {
        let side = SurroundMix.render(.sideLeft, among: [], channels: 2, band: []).mix[0]
        #expect(abs(side[0] + side[1]) < 0.4 && side[0] > 0.7)
    }

    @Test func tapChannelsFollowTheDeviceLayout() {
        // The order HDMI and WAV files use: back pair before the side pair.
        #expect(SystemAudioTap.channelOrder(labels: [1, 2, 3, 4, 33, 34, 5, 6], tapChannels: 8) == [0, 1, 2, 3, 6, 7, 4, 5])
        #expect(SystemAudioTap.channelOrder(labels: [1, 2, 3, 4, 5, 6], tapChannels: 6) == [0, 1, 2, 3, 4, 5, 4, 5])
        #expect(SystemAudioTap.channelOrder(labels: [], tapChannels: 16) == Array(0..<8))
    }
}

@Suite struct SpeakerRosterTests {
    let tv = OutputDevice(uid: "tv-1", name: "LG TV", kind: .tv)
    let builtIn = OutputDevice(uid: "built-in", name: "MacBook Speakers", kind: .mac)

    @Test func lettersAreGivenInOrderAndRemembered() {
        var roster = SpeakerRoster(known: [:], legacyTrim: 0.004)
        #expect(roster.outputs(of: SpeakerRoster.leader).map(\.settings.id) == [.a])
        #expect(roster.outputs(of: "mac-2").map(\.settings.id) == [.b])
        #expect(roster.outputs(of: "mac-2")[0].settings.trimSeconds == 0.004, "timing from the two-speaker version is kept")
        #expect(roster.outputs(of: "mac-3")[0].settings.id.rawValue == "C")
        roster.update(.b) { $0.role = .center }
        var restored = SpeakerRoster(known: roster.known)
        #expect(restored.outputs(of: "mac-3")[0].settings.id.rawValue == "C")
        #expect(restored.outputs(of: "mac-2")[0].settings.role == .center)
    }

    @Test func addingAnOutputPinsTheMainOne() {
        var roster = SpeakerRoster(known: [:])
        _ = roster.outputs(of: "mac")
        roster.addOutput(tv, to: "mac", mainDevice: builtIn)
        let outputs = roster.outputs(of: "mac")
        #expect(outputs.map(\.output) == ["main", "tv-1"])
        #expect(outputs.map(\.settings.device) == [builtIn, tv])
        roster.removeOutput(.a)
        #expect(roster.outputs(of: "mac").count == 2, "the main output can't be removed")
        roster.removeOutput(.b)
        #expect(roster.outputs(of: "mac").map(\.settings.device) == [nil])
    }

    /// A roster that knows 26 devices, `host-0` to `host-25`, with the letters A to Z.
    private func fullRoster() -> SpeakerRoster {
        var roster = SpeakerRoster(known: [:])
        for index in 0..<26 { _ = roster.outputs(of: "host-\(index)") }
        return roster
    }

    @Test func lettersOfAbsentSpeakersAreReused() {
        var roster = fullRoster()
        roster.connected = Set((0..<25).map { "host-\($0)" } + ["newcomer"])
        #expect(roster.outputs(of: "newcomer")[0].settings.id == SpeakerID.all.last)
        #expect(Set(roster.known.values.map(\.id)).count == 26)
    }

    /// Several devices can join between two updates of the leader. It stops with an error if two of them share a letter.
    @Test(arguments: [["host-0", "new-1", "new-2"], ["host-0", "host-25", "new-1"], ["host-0", "new-1", "host-25"]])
    func devicesJoiningTogetherGetDifferentLetters(hosts: [String]) {
        var roster = fullRoster()
        roster.connected = Set(hosts)
        let letters = hosts.flatMap { roster.outputs(of: $0) }.map(\.settings.id)
        #expect(Set(letters).count == 3)
    }

    @Test func moreSpeakersThanLetters() {
        var roster = fullRoster()
        let hosts = (0..<30).map { "host-\($0)" }
        roster.connected = Set(hosts)
        #expect(hosts.flatMap { roster.outputs(of: $0) }.map(\.settings.id) == SpeakerID.all, "the last four wait")
        roster.addOutput(tv, to: "host-0", mainDevice: builtIn)
        #expect(roster.outputs(of: "host-0").count == 1)
        roster.connected.remove("host-3")
        #expect(roster.outputs(of: "host-29").map(\.settings.id.rawValue) == ["D"])
    }

    @Test func forgetsSpeakersWithoutALetter() {
        let nameless = SpeakerSettings(id: SpeakerID(rawValue: "?"))
        #expect(SpeakerRoster(known: ["x/main": nameless, "y/main": nameless]).known.isEmpty)
    }
}
