import Foundation
import Testing
@testable import SyncProtocol

@Suite struct PairingTests {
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
        #expect(Pairing.leader(found: [LeaderIdentity(id: "3", name: "Mac A")], saved: mine) != .join(mine))
    }

    @Test func recognizesALeaderSavedBeforeItHadAnID() {
        #expect(Pairing.leader(found: [other, mine], saved: LeaderIdentity(id: "Mac A", name: "Mac A")) == .join(mine))
    }

    @Test func staysWithTheSameFollower() {
        let b = Pairing.FollowerLink(connection: UUID(), nodeID: "B")
        let bAgain = Pairing.FollowerLink(connection: UUID(), nodeID: "B")
        let c = Pairing.FollowerLink(connection: UUID(), nodeID: "C")
        #expect(Pairing.follower(connected: [], nodeID: "B") == nil)
        #expect(Pairing.follower(connected: [c, b], nodeID: nil) == c)
        #expect(Pairing.follower(connected: [c, b], nodeID: "B") == b)
        #expect(Pairing.follower(connected: [b, c, bAgain], nodeID: "B") == bAgain)
        #expect(Pairing.follower(connected: [c], nodeID: "B") == c)
    }
}
