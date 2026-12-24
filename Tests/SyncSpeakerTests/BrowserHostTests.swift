import Foundation
import Testing
@testable import SyncSpeaker

struct BrowserHostTests {
    /// A phone that went to sleep takes nothing, while the plans change up to 20 times a second. That must neither stop
    /// the leader nor leave the phone on an old plan once it wakes up.
    @Test func onlyTheNewestPlanWaitsForAStalledBrowser() async {
        let host = BrowserHost(hello: NodeHello(nodeID: "x", name: "Phone", kind: .phone))
        for index in 1...1_000 {
            host.play([OutputPlan(output: OutputPlan.main, render: SpeakerRender(), volume: Double(index), trimSeconds: 0)])
            host.sendAudio(Data([UInt8(index % 256)]))
        }
        var plans = host.plans.makeAsyncIterator(), audio = host.audio.makeAsyncIterator()
        #expect(await plans.next()?.volume == 1_000)
        #expect(await audio.next() == Data([UInt8(601 % 256)]), "the newest 400 blocks are kept")
    }
}
