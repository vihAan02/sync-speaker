import Foundation

/// What the leader remembers about one speaker.
struct SpeakerSettings: Codable, Equatable {
    var id: SpeakerID
    /// Picked by the user; nil leaves it to the layout.
    var role: SpeakerRole?
    /// Frequency range in Hz for `SpeakerRole.band`.
    var band = [200.0, 4_000.0]
    var level = 1.0
    /// Real-world output latency beyond what the device reports.
    var trimSeconds = 0.0
    /// The output it plays on. Nil for a device's main output that follows the system's choice.
    var device: OutputDevice?
}

/// Every speaker this leader has seen, by device and output. The same device gets its letter, role and timing back
/// whenever it returns.
struct SpeakerRoster {
    /// Host ID of the leader itself.
    static let leader = "leader"

    private(set) var known: [String: SpeakerSettings]
    /// Timing for the second speaker, carried over from an older version.
    var legacyTrim: Double?

    /// Host IDs of the devices that are here now. Their letters are never given to another speaker.
    var connected: Set<String> = []

    init(known: [String: SpeakerSettings], legacyTrim: Double? = nil) {
        // An earlier version could save "?" as the letter of several speakers.
        self.known = known.filter { SpeakerID.all.contains($0.value.id) }
        self.legacyTrim = legacyTrim
    }

    static func key(host: String, output: String) -> String { "\(host)/\(output)" }

    /// The outputs in use on a device: the main one, then those the user added. None if every letter is taken by a
    /// speaker that is here.
    mutating func outputs(of host: String) -> [(output: String, settings: SpeakerSettings)] {
        let main = Self.key(host: host, output: OutputPlan.main)
        if known[main] == nil { add(main) }
        guard let mainSettings = known[main] else { return [] }
        let prefix = Self.key(host: host, output: "")
        let added = known.filter { $0.key.hasPrefix(prefix) && $0.key != main }.sorted { $0.value.id < $1.value.id }
        return [(OutputPlan.main, mainSettings)] + added.map { (String($0.key.dropFirst(prefix.count)), $0.value) }
    }

    /// Starts using another output of a device. The main output then stays on the device it is on now, so that the two
    /// don't end up in the same place when the system's default output changes.
    mutating func addOutput(_ device: OutputDevice, to host: String, mainDevice: OutputDevice?) {
        let main = Self.key(host: host, output: OutputPlan.main)
        if let mainDevice, known[main]?.device == nil { known[main]?.device = mainDevice }
        let key = Self.key(host: host, output: device.uid)
        if known[key] == nil { add(key) }
        known[key]?.device = device
    }

    /// Stops using an added output. Once none are left, the main output follows the system's default device again.
    mutating func removeOutput(_ id: SpeakerID) {
        guard let key = key(of: id), let slash = key.firstIndex(of: "/"), !key.hasSuffix("/" + OutputPlan.main) else { return }
        known[key] = nil
        let host = String(key[..<slash])
        if outputs(of: host).count == 1 { known[Self.key(host: host, output: OutputPlan.main)]?.device = nil }
    }

    mutating func update(_ id: SpeakerID, _ change: (inout SpeakerSettings) -> Void) {
        if let key = key(of: id) { change(&known[key]!) }
    }

    private func key(of id: SpeakerID) -> String? { known.first { $0.value.id == id }?.key }

    private mutating func add(_ key: String) {
        let used = Set(known.values.map(\.id))
        guard let free = SpeakerID.all.first(where: { !used.contains($0) }) ?? recycled() else { return }
        known[key] = SpeakerSettings(id: free)
        if free == .b, let trim = legacyTrim {
            known[key]?.trimSeconds = trim
            legacyTrim = nil
        }
    }

    /// All 26 letters are taken: takes one from a speaker that isn't here.
    private mutating func recycled() -> SpeakerID? {
        let gone = known.filter { entry in !connected.contains { entry.key.hasPrefix(Self.key(host: $0, output: "")) } }
            .max { $0.value.id < $1.value.id }
        guard let gone else { return nil }
        known[gone.key] = nil
        return gone.value.id
    }
}
