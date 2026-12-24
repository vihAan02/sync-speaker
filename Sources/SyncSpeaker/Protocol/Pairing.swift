import Foundation

/// A leader as seen over Bonjour. `id` is random, made once per Mac, and survives restarts.
struct LeaderIdentity: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

/// Which leader a follower joins when several are in range.
/// Peer-to-peer Wi-Fi reaches past the local network, so "the only one there" may be a neighbour's.
///
/// This stops Macs from pairing by accident. It is not authentication: anyone nearby can copy an ID.
enum Pairing {
    enum LeaderChoice: Equatable {
        case join(LeaderIdentity)
        /// Several leaders, or none we know: the user has to pick one of these.
        case ask([LeaderIdentity])
        /// Nothing to join yet. `others` are in range but are not the saved leader.
        case wait(others: [LeaderIdentity])
    }

    /// - Parameter askFirst: don't join an unknown leader even if it is the only one found.
    static func leader(found: [LeaderIdentity], saved: LeaderIdentity?, askFirst: Bool = false) -> LeaderChoice {
        if let saved {
            // Leaders that predate IDs are saved under their name.
            let match = found.first { $0.id == saved.id } ?? found.first { $0.name == saved.id }
            return match.map { .join($0) } ?? .wait(others: found)
        }
        if found.isEmpty { return .wait(others: []) }
        return found.count == 1 && !askFirst ? .join(found[0]) : .ask(found)
    }
}
