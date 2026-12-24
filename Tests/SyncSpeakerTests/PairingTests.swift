import Testing
@testable import SyncSpeaker

struct PairingTests {
    let mine = LeaderIdentity(id: "1", name: "Mac A")
    let other = LeaderIdentity(id: "2", name: "Neighbour")

    @Test func joinsTheOnlyLeaderWhenNoneIsSaved() {
        #expect(Pairing.leader(found: [], saved: nil) == .wait(others: []))
        #expect(Pairing.leader(found: [mine], saved: nil) == .join(mine))
        #expect(Pairing.leader(found: [mine], saved: nil, askFirst: true) == .ask([mine]))
        #expect(Pairing.leader(found: [mine, other], saved: nil) == .ask([mine, other]))
    }

    @Test func joinsOnlyTheSavedLeader() {
        #expect(Pairing.leader(found: [other], saved: mine) == .wait(others: [other]))
        #expect(Pairing.leader(found: [other, mine], saved: mine) == .join(mine))
        // Same Mac, renamed.
        let renamed = LeaderIdentity(id: "1", name: "Studio")
        #expect(Pairing.leader(found: [renamed], saved: mine) == .join(renamed))
        // Same name, another Mac.
        let namesake = LeaderIdentity(id: "3", name: "Mac A")
        #expect(Pairing.leader(found: [namesake], saved: mine) == .wait(others: [namesake]))
    }

    @Test func recognizesALeaderSavedBeforeItHadAnID() {
        #expect(Pairing.leader(found: [other, mine], saved: LeaderIdentity(id: "Mac A", name: "Mac A")) == .join(mine))
    }
}
