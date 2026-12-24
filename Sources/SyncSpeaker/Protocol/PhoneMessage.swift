import Foundation

/// iOS companion → leader over `ws://<leader>:8080/ws/phone`.
/// Positions are ARKit world coordinates in meters (Y up); `forward` is the horizontal facing vector (x, z).
enum PhoneMessage: Codable, Equatable {
    case anchor(SpeakerAnchor)
    case pose(ListenerPose)
    case lock(Bool)
    case resetRoom
    /// Lets the listener A/B the effect while walking around.
    case spatialMode(SpatialMode)
    /// Makes every speaker with a screen show the target the phone's camera recognizes it by.
    case mapMode(Bool)
}

struct SpeakerAnchor: Codable, Equatable {
    var speaker: SpeakerID
    var position: [Double]
}

struct ListenerPose: Codable, Equatable {
    enum Tracking: String, Codable { case normal, limited, notAvailable }

    var position: [Double]
    var forward: [Double]?
    var tracking: Tracking
}
