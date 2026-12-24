import Testing
@testable import SyncSpeaker

/// Which screen each map mode target goes on.
@Suite struct MapScreensTests {
    private let mac = ScreenTarget(.a, on: OutputDevice(uid: "", name: "MacBook Speakers", kind: .mac))
    private let builtIn = MapScreens.Display(name: "Built-in Display", isBuiltIn: true)

    private func tv(_ letter: String, _ name: String) -> ScreenTarget {
        ScreenTarget(SpeakerID(rawValue: letter), on: OutputDevice(uid: name, name: name, kind: .tv))
    }

    private func display(_ name: String, mirrored: Bool = false) -> MapScreens.Display {
        MapScreens.Display(name: name, isMirrored: mirrored)
    }

    @Test func macAndItsTVsEachGetTheirOwnScreen() {
        let targets: Set = [mac, tv("B", "LG TV"), tv("C", "Samsung")]
        let chosen = MapScreens.choose(targets, among: [display("Samsung"), builtIn, display("LG TV")])
        #expect(chosen == [mac: 1, tv("B", "LG TV"): 2, tv("C", "Samsung"): 0])
    }

    @Test func macWithoutItsOwnScreenUsesOneThatIsLeft() {
        #expect(MapScreens.choose([mac], among: [display("Monitor")]) == [mac: 0])
        #expect(MapScreens.choose([mac, tv("B", "LG TV")], among: [display("LG TV"), display("Monitor")]) == [mac: 1, tv("B", "LG TV"): 0])
        // A closed MacBook on a TV: only the TV can show something.
        #expect(MapScreens.choose([mac, tv("B", "LG TV")], among: [display("LG TV")]) == [tv("B", "LG TV"): 0])
    }

    @Test func aTVThatCannotBeToldApartShowsNothing() {
        #expect(MapScreens.choose([tv("B", "LG TV")], among: [builtIn, display("LG TV"), display("LG TV")]).isEmpty)
        #expect(MapScreens.choose([tv("B", "LG TV")], among: [builtIn, display("Monitor 1"), display("Monitor 2")]).isEmpty)
        #expect(MapScreens.choose([tv("B", "LG TV")], among: [builtIn]).isEmpty)
        // Its sound and picture go by different names, but there is only one it can be.
        #expect(MapScreens.choose([tv("B", "AV Receiver")], among: [builtIn, display("LG TV")]) == [tv("B", "AV Receiver"): 1])
    }

    @Test func mirroredScreensShowNothing() {
        #expect(MapScreens.choose([mac, tv("B", "LG TV")], among: [MapScreens.Display(name: "Built-in Display", isBuiltIn: true, isMirrored: true)]).isEmpty)
    }

    @Test func soundbarHasNoScreen() {
        #expect(!SpeakerKind.speaker.hasScreen)
        for kind in [SpeakerKind.mac, .phone, .tablet, .computer, .tv] { #expect(kind.hasScreen) }
    }
}
