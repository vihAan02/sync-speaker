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

    /// The only leader to follow when there is no `leaderHost`; nil for whichever is nearby.
    var savedLeader: LeaderIdentity? {
        get {
            let data: Data? = self["savedLeader"]
            return data.flatMap { try? JSONDecoder().decode(LeaderIdentity.self, from: $0) }
        }
        set { self["savedLeader"] = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var spatialMode: SpatialMode {
        get { self["spatialMode"].flatMap(SpatialMode.init(rawValue:)) ?? .sweetSpot }
        set { self["spatialMode"] = newValue.rawValue }
    }

    /// The sound input the leader plays; nil for what the Mac plays.
    var soundInput: UIState.SoundInput? {
        get {
            let data: Data? = self["soundInput"]
            return data.flatMap { try? JSONDecoder().decode(UIState.SoundInput.self, from: $0) }
        }
        set { self["soundInput"] = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var playoutLatencyMs: Double {
        get { self["playoutLatencyMs"] ?? SyncConstants.defaultPlayoutLatencyMs }
        set { self["playoutLatencyMs"] = newValue }
    }

    /// The same for a sound input, where a picture goes with the sound: by default no longer than the speakers need.
    var inputLatencyMs: Double {
        get { self["inputLatencyMs"] ?? SyncConstants.playoutLatencyRangeMs.lowerBound }
        set { self["inputLatencyMs"] = newValue }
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

    /// Identifies this Mac: to a leader, so its role and timing are remembered, and to followers, so they stay with it.
    var nodeID: String {
        if let id: String = self["nodeID"] { return id }
        let id = UUID().uuidString
        self["nodeID"] = id
        return id
    }

    /// Letter, role, level and timing of every speaker this leader has seen.
    var speakers: [String: SpeakerSettings] {
        get {
            let data: Data? = self["speakers"]
            return data.flatMap { try? JSONDecoder().decode([String: SpeakerSettings].self, from: $0) } ?? [:]
        }
        set { self["speakers"] = try? JSONEncoder().encode(newValue) }
    }

    /// Timing of the second Mac from versions that only had two speakers. Reading it hands it over.
    func takeLegacyFollowerTrim() -> Double? {
        defer { UserDefaults.standard.removeObject(forKey: "followerTrimSeconds") }
        return self["followerTrimSeconds"]
    }

    /// Distance between the first two speakers, from calibration.
    var baselineMeters: Double? {
        get { self["baselineMeters"] }
        set { self["baselineMeters"] = newValue }
    }

    /// ARKit world positions of the speakers, keyed by SpeakerID raw value.
    var anchors: [SpeakerID: [Double]] {
        get {
            let raw: [String: [Double]] = self["anchors"] ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.map { (SpeakerID(rawValue: $0), $1) })
        }
        set { self["anchors"] = Dictionary(uniqueKeysWithValues: newValue.map { ($0.rawValue, $1) }) }
    }
}

enum HostNames {
    /// This Mac's address on the local network, for devices that can't look up ".local" names, such as many TVs.
    static var localIPv4: String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        let found = sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { entry -> (String, String)? in
            guard let entry = entry?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING | IFF_LOOPBACK) == UInt32(IFF_UP | IFF_RUNNING) else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                              NI_NUMERICHOST) == 0 else { return nil }
            return (String(cString: entry.ifa_name), String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
        }
        // Wi-Fi and Ethernet are en0, en1, …; anything else is a VPN or a virtual machine.
        return found.filter { $0.0.hasPrefix("en") }.min { $0.0 < $1.0 }?.1
    }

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
