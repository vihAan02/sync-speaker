import Foundation
import Synchronization

/// Persisted node configuration (UserDefaults).
final class SettingsStore: Sendable {
    /// Session-only volume (e.g. `--volume 0` for silent test runs); never persisted.
    private let volumeOverride: Mutex<Double?>

    init(volumeOverride: Double? = nil) {
        self.volumeOverride = Mutex(volumeOverride)
    }

    private subscript<T>(key: String) -> T? {
        get { UserDefaults.standard.object(forKey: key) as? T }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    var role: NodeRole? {
        get { self["role"].flatMap(NodeRole.init(rawValue:)) }
        set { self["role"] = newValue?.rawValue }
    }

    var leaderHost: String? {
        get { self["leaderHost"] }
        set { self["leaderHost"] = newValue }
    }

    var spatialMode: SpatialMode {
        get { self["spatialMode"].flatMap(SpatialMode.init(rawValue:)) ?? .sweetSpot }
        set { self["spatialMode"] = newValue.rawValue }
    }

    var playoutLatencyMs: Double {
        get { self["playoutLatencyMs"] ?? SyncConstants.defaultPlayoutLatencyMs }
        set { self["playoutLatencyMs"] = newValue }
    }

    var masterVolume: Double {
        get { volumeOverride.withLock { $0 } ?? self["masterVolume"] ?? 1 }
        set {
            let overridden = volumeOverride.withLock { volume in
                if volume != nil { volume = newValue }
                return volume != nil
            }
            if !overridden { self["masterVolume"] = newValue }
        }
    }

    /// Extra latency applied on the follower (speaker B), from acoustic calibration.
    var followerTrimSeconds: Double {
        get { self["followerTrimSeconds"] ?? 0 }
        set { self["followerTrimSeconds"] = newValue }
    }

    var baselineMeters: Double? {
        get { self["baselineMeters"] }
        set { self["baselineMeters"] = newValue }
    }

    /// ARKit world positions of the speakers, keyed by SpeakerID raw value.
    var anchors: [SpeakerID: [Double]] {
        get {
            let raw: [String: [Double]] = self["anchors"] ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in SpeakerID(rawValue: k).map { ($0, v) } })
        }
        set { self["anchors"] = Dictionary(uniqueKeysWithValues: newValue.map { ($0.rawValue, $1) }) }
    }
}

enum HostNames {
    /// "Name.local", for Bonjour and HTTP links.
    static var localHostName: String {
        let name = ProcessInfo.processInfo.hostName
        return name.hasSuffix(".local") ? name : name + ".local"
    }

    /// Friendly name, for display.
    static var computerName: String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }
}
