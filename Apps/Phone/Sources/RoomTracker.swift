import ARKit
import Foundation
import Observation
import simd

/// ARKit world tracking in three steps: scan the room into a map, place the speakers by tapping them in the camera
/// view (in map mode the camera finds those with a screen by itself), then stream the listener's position and facing direction to the leader while they walk around.
@MainActor
@Observable
final class RoomTracker: NSObject {
    enum Tracking: Equatable {
        case notStarted, normal, limited(String), notAvailable
    }

    enum Phase: Equatable {
        /// A saved room exists; waiting for the user to resume it or scan again.
        case choose
        /// Restoring a saved room. Poses are held back until ARKit recognizes the space.
        case relocalizing
        case scanning
        case placing
        case listening
    }

    nonisolated static let isSupported = ARWorldTrackingConfiguration.isSupported
    /// LiDAR devices reconstruct a full room mesh; the rest detect flat planes.
    nonisolated static let supportsMesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)

    let session = ARSession()
    private(set) var phase: Phase = .scanning
    private(set) var tracking: Tracking = .notStarted
    /// How much of the visible space ARKit has mapped.
    private(set) var mapping: ARFrame.WorldMappingStatus = .notAvailable
    /// Square meters of reconstructed surface: mesh on LiDAR devices, detected planes otherwise.
    private(set) var surfaceArea: Float = 0
    private(set) var position = SIMD3<Float>(0, 0, 0)
    /// Horizontal facing vector (x, z), unit length.
    private(set) var forward = SIMD2<Float>(0, -1)
    private(set) var anchors: [SpeakerID: SIMD3<Float>] = [:]
    /// How many speakers the camera has found by their map mode target.
    private(set) var found = 0
    private(set) var locked = false
    private(set) var interrupted = false
    private(set) var hasSavedRoom = FileManager.default.fileExists(atPath: RoomTracker.roomURL.path)
    /// One-line result of the last save or restore, shown under the controls.
    private(set) var roomNotice: String?
    private(set) var failure: String?

    /// Messages for the leader: poses at ~30 Hz, speaker anchors, resets and lock changes.
    @ObservationIgnored var onMessage: (@MainActor (PhoneMessage) -> Void)?
    /// Whether the speakers are showing their targets.
    @ObservationIgnored var mapMode = false
    /// What each speaker is, which says where it is relative to its target.
    @ObservationIgnored var kinds: [SpeakerID: SpeakerKind] = [:]
    @ObservationIgnored private var fixes: [SpeakerID: MarkerFix] = [:]
    /// The camera leaves these alone.
    @ObservationIgnored private var placedByHand: Set<SpeakerID> = []
    @ObservationIgnored private let markerQueue = DispatchQueue(label: "syncspeaker.markers", qos: .userInitiated)
    @ObservationIgnored private var isReadingMarkers = false
    @ObservationIgnored private var lastRead: TimeInterval = 0
    @ObservationIgnored private var lastSent: TimeInterval = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var speakerAnchors: [SpeakerID: ARAnchor] = [:]
    @ObservationIgnored private var sentAnchors: [SpeakerID: SIMD3<Float>] = [:]
    @ObservationIgnored private var surfaceAreas: [UUID: Float] = [:]
    /// Relocalized before the saved speaker anchors came back; jump to listening once they do.
    @ObservationIgnored private var awaitingRestoredSpeakers = false

    override init() {
        super.init()
        session.delegate = self
    }

    var isReadyToPlace: Bool {
        tracking == .normal && (mapping == .extending || mapping == .mapped || surfaceArea >= 3)
    }

    /// Lining speakers up for the listener takes at least two. Speakers without a place still play, just not adjusted.
    var canListen: Bool { anchors.count > 1 }

    func distance(to speaker: SpeakerID) -> Float? {
        anchors[speaker].map { simd_distance($0.ground, position.ground) }
    }

    // MARK: Phases

    func start() {
        guard !started else { return }
        started = true
        guard Self.isSupported else {
            tracking = .notAvailable
            return
        }
        phase = hasSavedRoom ? .choose : .scanning
        session.run(Self.configuration())
    }

    /// Forgets the speakers and maps the room from scratch.
    func scanNewRoom() {
        clearRoom()
        phase = .scanning
        session.run(Self.configuration(), options: [.resetTracking, .removeExistingAnchors])
        onMessage?(.resetRoom)
    }

    /// Reloads the saved map. ARKit restores the speaker anchors once the camera recognizes the room.
    func resumeSavedRoom() {
        do {
            let data = try Data(contentsOf: Self.roomURL)
            guard let map = try NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            clearRoom()
            phase = .relocalizing
            session.run(Self.configuration(worldMap: map), options: [.resetTracking, .removeExistingAnchors])
        } catch {
            try? FileManager.default.removeItem(at: Self.roomURL)
            hasSavedRoom = false
            scanNewRoom()
            roomNotice = "The saved room couldn't be opened. Scan it again."
        }
    }

    /// Back to scanning without losing the map or the placed speakers.
    func scanMore() {
        phase = .scanning
    }

    func placeSpeakers() {
        phase = .placing
    }

    func startListening() {
        guard canListen else { return }
        phase = .listening
        if mapMode { setMapMode(false) }
        onMessage?(.spatialMode(.sweetSpot))
        saveRoom()
    }

    // MARK: Speakers

    /// Drops a speaker marker where the user pointed it out.
    func placeSpeaker(_ speaker: SpeakerID, at point: SIMD3<Float>) {
        placedByHand.insert(speaker)
        // Turn the marker's screen toward the phone, the way a real speaker faces the person placing it.
        var toPhone = (position - point).ground
        if simd_length(toPhone) < 0.05 { toPhone = -forward }
        place(speaker, at: point, facing: toPhone)
    }

    private func place(_ speaker: SpeakerID, at point: SIMD3<Float>, facing: SIMD2<Float>) {
        var transform = simd_float4x4(simd_quatf(angle: atan2(facing.x, facing.y), axis: [0, 1, 0]))
        transform.columns.3 = SIMD4(point, 1)

        awaitingRestoredSpeakers = false
        if let old = speakerAnchors[speaker] { session.remove(anchor: old) }
        let anchor = ARAnchor(name: Self.anchorPrefix + speaker.rawValue, transform: transform)
        speakerAnchors[speaker] = anchor
        anchors[speaker] = point
        session.add(anchor: anchor)
        sendAnchor(speaker, force: true)
        if phase == .listening { saveRoom() }
    }

    /// Has the speakers show their targets, and looks for all of them again.
    func setMapMode(_ on: Bool) {
        mapMode = on
        (fixes, placedByHand) = ([:], [])
        onMessage?(.mapMode(on))
    }

    /// Looks for map mode targets in a camera picture, away from the main thread and at most ten times a second.
    private func readMarkers(in picture: CVPixelBuffer, intrinsics: simd_float3x3, camera: simd_float4x4, timestamp: TimeInterval) {
        guard mapMode, phase == .scanning || phase == .placing, tracking == .normal, !isReadingMarkers,
              timestamp - lastRead >= 0.1 else { return }
        isReadingMarkers = true
        lastRead = timestamp
        nonisolated(unsafe) let picture = picture
        markerQueue.async {
            let sightings = MarkerSighting.find(in: picture, intrinsics: simd_double3x3(intrinsics))
            DispatchQueue.main.async {
                self.isReadingMarkers = false
                self.place(sightings, camera: simd_double4x4(camera))
            }
        }
    }

    /// Places the speakers the camera sees, and moves them as more pictures make their position more certain.
    func place(_ sightings: [MarkerSighting], camera: simd_double4x4) {
        guard mapMode, phase == .scanning || phase == .placing else { return }
        for sighting in sightings {
            let speaker = sighting.marker.speaker
            guard !placedByHand.contains(speaker) else { continue }
            var fix = fixes[speaker] ?? MarkerFix()
            let isNew = !fix.isPlaced
            fix.add(sighting, camera: camera)
            fixes[speaker] = fix
            guard fix.isPlaced else { continue }
            if isNew { found += 1 }
            let point = SIMD3<Float>(fix.position(of: kinds[speaker] ?? .mac))
            if !isNew, let current = anchors[speaker], simd_distance(current, point) < 0.015 { continue }
            place(speaker, at: point, facing: SIMD3<Float>(fix.facing).ground)
        }
    }

    func setLocked(_ value: Bool) {
        locked = value
        onMessage?(.lock(value))
    }

    /// Everything the leader needs after (re)connecting, since it may hold anchors from an older session.
    func leaderSync() -> [PhoneMessage] {
        guard phase != .choose, phase != .relocalizing, Self.isSupported else { return [] }
        sentAnchors = [:]
        var messages: [PhoneMessage] = [.resetRoom]
        for (speaker, p) in anchors.sorted(by: { $0.key < $1.key }) {
            messages.append(.anchor(SpeakerAnchor(speaker: speaker, position: p.doubles)))
            sentAnchors[speaker] = p
        }
        messages.append(.lock(locked))
        // The leader ends map mode when it loses the phone.
        if mapMode { messages.append(.mapMode(true)) }
        return messages
    }

    private nonisolated static let anchorPrefix = "syncspeaker."

    nonisolated static func speaker(for anchor: ARAnchor) -> SpeakerID? {
        SpeakerID(name: anchor.name, prefix: anchorPrefix)
    }

    /// Sends a speaker position when it is new or ARKit has refined it by more than 2 cm.
    private func sendAnchor(_ speaker: SpeakerID, force: Bool = false) {
        guard let p = anchors[speaker], phase != .choose, phase != .relocalizing else { return }
        if !force, let sent = sentAnchors[speaker], simd_distance(sent, p) < 0.02 { return }
        sentAnchors[speaker] = p
        onMessage?(.anchor(SpeakerAnchor(speaker: speaker, position: p.doubles)))
    }

    private func clearRoom() {
        anchors = [:]
        speakerAnchors = [:]
        sentAnchors = [:]
        fixes = [:]
        placedByHand = []
        surfaceAreas = [:]
        surfaceArea = 0
        awaitingRestoredSpeakers = false
        mapping = .notAvailable
        locked = false
        interrupted = false
        roomNotice = nil
    }

    // MARK: Saved room

    private nonisolated static var roomURL: URL {
        URL.applicationSupportDirectory.appending(path: "room.arworldmap")
    }

    private nonisolated static func configuration(worldMap: ARWorldMap? = nil) -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if supportsMesh {
            config.sceneReconstruction = .mesh
        }
        config.initialWorldMap = worldMap
        return config
    }

    /// Archives the current map with its speaker anchors so the room can be restored without rescanning.
    private func saveRoom() {
        session.getCurrentWorldMap { map, error in
            var problem: String?
            if let map {
                do {
                    let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    try FileManager.default.createDirectory(at: URL.applicationSupportDirectory,
                                                            withIntermediateDirectories: true)
                    try data.write(to: Self.roomURL, options: .atomic)
                } catch {
                    problem = error.localizedDescription
                }
            } else {
                problem = "look around the speakers a bit more"
            }
            DispatchQueue.main.async {
                if let problem {
                    self.roomNotice = "Room not saved yet: \(problem)."
                } else {
                    self.hasSavedRoom = true
                    self.roomNotice = "Room saved. Next time you can restore it without scanning."
                }
            }
        }
    }

    // MARK: Session updates

    private func update(transform: simd_float4x4, tracking: Tracking, mapping: ARFrame.WorldMappingStatus, timestamp: TimeInterval) {
        if self.tracking != tracking { self.tracking = tracking }
        if self.mapping != mapping { self.mapping = mapping }
        if tracking == .normal {
            if interrupted { interrupted = false }
            if phase == .relocalizing { didRelocalize() }
        }

        position = transform.position
        // The back camera looks along its -Z axis, the direction the user faces while holding the phone.
        let back = transform.columns.2
        let horizontal = SIMD2(-back.x, -back.z)
        if simd_length(horizontal) > 0.2 { forward = simd_normalize(horizontal) }

        // Poses only mean something to the planner once two speakers are in this session's coordinates.
        guard phase == .placing || phase == .listening, canListen, timestamp - lastSent >= 1.0 / 30, !locked else { return }
        lastSent = timestamp
        let state: ListenerPose.Tracking = switch tracking {
        case .normal: .normal
        case .limited: .limited
        case .notAvailable, .notStarted: .notAvailable
        }
        onMessage?(.pose(ListenerPose(position: position.doubles, forward: [Double(forward.x), Double(forward.y)], tracking: state)))
    }

    private func didRelocalize() {
        phase = canListen ? .listening : .placing
        awaitingRestoredSpeakers = !canListen
        roomNotice = "Room restored."
        leaderSync().forEach { onMessage?($0) }
    }

    private func ingest(_ added: [ARAnchor]) {
        var areaChanged = false
        for anchor in added {
            if let speaker = Self.speaker(for: anchor) {
                // A replaced marker can still report once; only follow the current one.
                if let current = speakerAnchors[speaker], current.identifier != anchor.identifier { continue }
                speakerAnchors[speaker] = anchor
                let p = anchor.transform.position
                if anchors[speaker].map({ simd_distance($0, p) > 0.002 }) ?? true { anchors[speaker] = p }
                sendAnchor(speaker)
                if awaitingRestoredSpeakers, phase == .placing, canListen {
                    awaitingRestoredSpeakers = false
                    phase = .listening
                }
            } else if let mesh = anchor as? ARMeshAnchor {
                surfaceAreas[anchor.identifier] = mesh.geometry.surfaceArea
                areaChanged = true
            } else if let plane = anchor as? ARPlaneAnchor, !Self.supportsMesh {
                surfaceAreas[anchor.identifier] = plane.planeExtent.width * plane.planeExtent.height
                areaChanged = true
            }
        }
        if areaChanged { surfaceArea = surfaceAreas.values.reduce(0, +) }
    }

    private func remove(_ removed: [ARAnchor]) {
        for anchor in removed {
            if let speaker = Self.speaker(for: anchor), speakerAnchors[speaker]?.identifier == anchor.identifier {
                speakerAnchors[speaker] = nil
                anchors[speaker] = nil
            }
            surfaceAreas[anchor.identifier] = nil
        }
        surfaceArea = surfaceAreas.values.reduce(0, +)
    }
}

extension RoomTracker: ARSessionDelegate {
    // ARSession delivers delegate callbacks on the main queue by default.

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let (transform, mapping, timestamp) = (frame.camera.transform, frame.worldMappingStatus, frame.timestamp)
        let tracking: Tracking = switch frame.camera.trackingState {
        case .normal: .normal
        case .notAvailable: .notAvailable
        case .limited(.initializing): .limited("initializing")
        case .limited(.excessiveMotion): .limited("moving too fast")
        case .limited(.insufficientFeatures): .limited("point at a textured surface")
        case .limited(.relocalizing): .limited("relocalizing")
        case .limited: .limited("limited")
        }
        let (picture, intrinsics) = (frame.capturedImage, frame.camera.intrinsics)
        MainActor.assumeIsolated {
            update(transform: transform, tracking: tracking, mapping: mapping, timestamp: timestamp)
            readMarkers(in: picture, intrinsics: intrinsics, camera: transform, timestamp: timestamp)
        }
    }

    nonisolated func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        MainActor.assumeIsolated { ingest(anchors) }
    }

    nonisolated func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        MainActor.assumeIsolated { ingest(anchors) }
    }

    nonisolated func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        MainActor.assumeIsolated { remove(anchors) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            failure = (error as? ARError)?.code == .cameraUnauthorized
                ? "Camera access is off. Turn it on in Settings › SyncSpeaker to map the room."
                : error.localizedDescription
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        MainActor.assumeIsolated { interrupted = true }
    }

    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        true
    }
}

extension SIMD3<Float> {
    /// The horizontal (x, z) part.
    var ground: SIMD2<Float> { SIMD2(x, z) }
    var doubles: [Double] { [Double(x), Double(y), Double(z)] }
}

extension simd_double3x3 {
    init(_ m: simd_float3x3) { self.init(SIMD3<Double>(m.columns.0), SIMD3<Double>(m.columns.1), SIMD3<Double>(m.columns.2)) }
}

extension simd_double4x4 {
    init(_ m: simd_float4x4) {
        self.init(SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3))
    }
}

extension simd_float4x4 {
    var position: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
}

extension SpeakerID {
    /// Reads the speaker back from a node or anchor name like "marker.A".
    init?(name: String?, prefix: String) {
        guard let name, name.hasPrefix(prefix) else { return nil }
        self.init(rawValue: String(name.dropFirst(prefix.count)))
    }
}

extension ARMeshGeometry {
    /// Total triangle area in square meters.
    var surfaceArea: Float {
        guard vertices.format == .float3, faces.bytesPerIndex == MemoryLayout<UInt32>.size,
              faces.indexCountPerPrimitive == 3 else { return 0 }
        let vertexBase = vertices.buffer.contents().advanced(by: vertices.offset)
        let stride = vertices.stride
        let indices = faces.buffer.contents()
        func vertex(_ face: Int, _ corner: Int) -> SIMD3<Float> {
            let index = Int(indices.loadUnaligned(fromByteOffset: (face * 3 + corner) * 4, as: UInt32.self))
            let v = vertexBase.loadUnaligned(fromByteOffset: index * stride, as: (Float, Float, Float).self)
            return SIMD3(v.0, v.1, v.2)
        }
        var area: Float = 0
        for face in 0..<faces.count {
            let a = vertex(face, 0)
            area += simd_length(simd_cross(vertex(face, 1) - a, vertex(face, 2) - a))
        }
        return area / 2
    }
}
