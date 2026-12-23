import ARKit
import SceneKit
import SwiftUI

@main struct HarnessApp: App { var body: some Scene { WindowGroup { Color.black.task { await Harness.run() } } } }

@MainActor enum Harness {
    static let dir = URL.documentsDirectory
    static var log = ""
    static func say(_ s: String) { log += s + "\n" }
    static func state(_ many: Bool = false, _ mode: String = "sweetSpot") -> UIState { try! JSONDecoder().decode(UIState.self, from: Data((many ? manyJSON : twoJSON).replacingOccurrences(of: "sweetSpot", with: mode).utf8)) }
    static let twoJSON = #"{"leaderName": "MacBook Pro", "addresses": ["http://192.168.1.20:8080"], "speakers": [{"id": "A", "name": "MacBook Pro", "kind": "mac", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "left", "delaySeconds": 0.0022, "gain": 0.69, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "B", "name": "Air", "kind": "mac", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "right", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}], "availableOutputs": [], "outdated": [], "room": {"speakers": {"A": {"x": -1, "z": 0}, "B": {"x": 1, "z": 0}}, "locked": false, "tracking": "normal", "anchored": true}, "spatialMode": "sweetSpot", "playoutLatencyMs": 300, "effectiveLatencyMs": 300, "masterVolume": 1, "music": {"running": false, "state": "stopped"}, "capture": {"active": true, "sampleRate": 48000, "channels": 2, "levelDb": -20, "dropped": 0}, "calibration": {"status": "idle"}}"#
    static let manyJSON = #"{"leaderName": "MacBook Pro", "addresses": ["http://192.168.1.20:8080"], "speakers": [{"id": "A", "name": "MacBook Pro", "kind": "mac", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "sideLeft", "delaySeconds": 0.0022, "gain": 0.69, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "B", "name": "MacBook Air with a long name", "kind": "mac", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "sideRight", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "C", "name": "MacBook Pro", "kind": "tv", "connected": true, "removable": true, "device": "LG TV", "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "stereo", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "D", "name": "iPad", "kind": "tablet", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "backLeft", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "E", "name": "My iPhone", "kind": "phone", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "effects", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "F", "name": "Studio", "kind": "mac", "connected": true, "removable": false, "device": null, "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "backRight", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}, {"id": "G", "name": "Studio", "kind": "speaker", "connected": false, "removable": true, "device": "Gone", "band": [200, 4000], "level": 1, "trimMs": 0, "clock": {"offsetMs": 0, "jitterMs": 0, "rttMs": 0, "skewPpm": 0, "samples": 1}, "playout": {"locked": true, "errorMs": 0, "ratioPpm": 0, "bufferMs": 250, "delayMs": 0, "gain": 1, "peakDb": -9, "underruns": 0, "resyncs": 0, "outputLatencyMs": 10, "trimMs": 0}, "target": {"role": "stereo", "delaySeconds": 0.0, "gain": 1.0, "mix": [[1, 0], [0, 1]], "punch": 0}}], "availableOutputs": [], "outdated": [], "room": {"speakers": {"A": {"x": -1, "z": 0}, "B": {"x": 1, "z": 0}}, "locked": false, "tracking": "normal", "anchored": true}, "spatialMode": "sweetSpot", "playoutLatencyMs": 300, "effectiveLatencyMs": 300, "masterVolume": 1, "music": {"running": false, "state": "stopped"}, "capture": {"active": true, "sampleRate": 48000, "channels": 2, "levelDb": -20, "dropped": 0}, "calibration": {"status": "idle"}}"#
    static func connect(_ c: LeaderConnection, _ up: Bool) {
        c.current = DiscoveredLeader(name: "MacBook Pro", host: "h.local", httpPort: 8080)
                c.status = up ? .connected : .connecting
    }
    static func shot(_ name: String, dark: Bool = false, _ view: some View) async {
        let scene = UIApplication.shared.connectedScenes.first as! UIWindowScene
        let window = UIWindow(windowScene: scene); window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: view); window.windowLevel = .alert; window.isHidden = false
        try? await Task.sleep(for: .milliseconds(260))
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try! image.pngData()!.write(to: dir.appending(path: name + ".png")); window.isHidden = true
    }
    static func screens() async {
        typealias Setup = (RoomTracker, LeaderConnection) -> Void
        let placed: (RoomTracker) -> Void = { $0.anchors = [.a: [-0.9, 0.7, -1.2], .b: [1.1, 0.8, -0.9]]; $0.position = [0.2, 1.4, 0.8]; $0.forward = simd_normalize([-0.2, -1]) }
        let cases: [(String, Bool, Bool, Setup)] = [
            ("unsupported", false, false, { _, _ in }), ("unsupported-connected", false, false, { connect($1, true) }),
            ("failed", true, true, { t, _ in t.failure = "Camera access is off." }),
            ("choose", true, true, { t, _ in t.phase = .choose }), ("relocalizing", true, true, { t, c in t.phase = .relocalizing; t.tracking = .limited("relocalizing"); connect(c, false) }),
            ("scan-mesh", true, true, { t, _ in t.phase = .scanning; t.tracking = .limited("moving too fast"); t.mapping = .limited; t.surfaceArea = 1.234 }),
            ("scan-plane", true, false, { t, _ in t.phase = .scanning; t.tracking = .normal; t.mapping = .notAvailable; t.surfaceArea = 2.9 }),
            ("scan-ready-extending", true, true, { t, c in t.phase = .scanning; t.tracking = .normal; t.mapping = .extending; connect(c, true); t.roomNotice = "The saved room couldn't be opened. Scan it again." }),
            ("scan-ready-mapped", true, false, { t, _ in t.phase = .scanning; t.tracking = .normal; t.mapping = .mapped; t.surfaceArea = 12 }),
            ("scan-ready-area", true, false, { t, _ in t.phase = .scanning; t.tracking = .normal; t.mapping = .limited; t.surfaceArea = 3 }),
            ("place-none", true, true, { t, _ in t.phase = .placing; t.tracking = .normal }), ("place-one", true, true, { t, _ in t.phase = .placing; t.anchors = [.b: [1, 0, 1]]; t.interrupted = true }),
            ("place-both", true, true, { t, c in t.phase = .placing; placed(t); connect(c, true); c.state = state() }),
            ("listen-offline", true, true, { t, _ in t.phase = .listening; placed(t); t.tracking = .normal; t.locked = true }),
            ("listen-live", true, true, { t, c in t.phase = .listening; placed(t); t.tracking = .normal; connect(c, true); c.state = state(); t.roomNotice = "Room saved." }),
            ("listen-mono-off", true, true, { t, c in t.phase = .listening; placed(t); t.tracking = .notAvailable; connect(c, true); c.state = state(false, "off") }),
            ("place-many", true, true, { t, c in t.phase = .placing; placed(t); connect(c, true); c.state = state(true) }),
            ("listen-many", true, true, { t, c in t.phase = .listening; placed(t); t.anchors[SpeakerID(rawValue: "C")] = [0, 1, -2.4]; t.anchors[SpeakerID(rawValue: "F")] = [1.4, 1, 2]; t.tracking = .normal; connect(c, true); c.state = state(true) }),
        ]
        func mapped(_ many: Bool, _ on: Bool) -> UIState { var u = state(many); u.mapMode = on; return u }
        let maps: [(String, Bool, Bool, Setup)] = [
            ("map-scan-off", true, true, { t, c in t.phase = .scanning; t.tracking = .normal; t.mapping = .limited; t.surfaceArea = 2; connect(c, true); c.state = mapped(false, false) }),
            ("map-scan-on", true, true, { t, c in t.phase = .scanning; t.tracking = .normal; t.mapping = .extending; t.surfaceArea = 5; t.anchors = [.a: [-0.9, 0.7, -1.2]]; connect(c, true); c.state = mapped(false, true) }),
            ("map-scan-done", true, true, { t, c in t.phase = .scanning; t.tracking = .normal; t.mapping = .mapped; t.surfaceArea = 9; placed(t); connect(c, true); c.state = mapped(false, true) }),
            ("map-place-on", true, true, { t, c in t.phase = .placing; t.tracking = .normal; t.anchors = [.a: [-0.9, 0.7, -1.2]]; connect(c, true); c.state = mapped(true, true) }),
            ("map-oldleader", true, true, { t, c in t.phase = .placing; t.tracking = .normal; connect(c, true); c.state = state() }),
            ("map-offline", true, true, { t, c in t.phase = .placing; t.tracking = .normal }),
        ]
        do { let p = PhoneSpeaker(); p.isOn = true; p.isPlaying = true; p.name = "iPhone"; p.letter = SpeakerID(rawValue: "D"); p.status = "Playing: Side left"; let c = LeaderConnection(); await shot("speaker-playing", SpeakerScreen(connection: c, speaker: p)); p.mapMode = true; await shot("speaker-map", SpeakerScreen(connection: c, speaker: p)) }
        for (name, supported, mesh, setup) in maps + (ProcessInfo.processInfo.environment["ONLY_MAP"] == nil ? cases : []) { for dark in [false, true] {
            RoomTracker.isSupported = supported; RoomTracker.supportsMesh = mesh
            let t = RoomTracker(), c = LeaderConnection(); setup(t, c)
            await shot("screen-\(name)-\(dark ? "dark" : "light")", dark: dark, RoomScreen(connection: c, tracker: t, ownSpeaker: SpeakerID(rawValue: "E")))
        } }
        let c = LeaderConnection(); await shot("connect-empty", ConnectSheet(connection: c))
        c.leaders = [.init(name: "MacBook Pro", host: "a", httpPort: 1), .init(name: "Studio", host: "b", httpPort: 1)]; c.lastError = "Can't find a on this network."; await shot("connect-list", ConnectSheet(connection: c))
        await shot("speaker-off", SpeakerScreen(connection: c, speaker: PhoneSpeaker())); let playing = PhoneSpeaker(); playing.isOn = true; playing.status = "Getting in step…"; await shot("speaker-wait", dark: true, SpeakerScreen(connection: c, speaker: playing))
        await shot("remote-none", RemoteScreen(connection: LeaderConnection()))
    }
    static func f(_ v: Float) -> String { String(format: "%.5f", v) }
    static func dump(_ n: SCNNode, _ depth: Int = 0) {
        let p = n.position, e = n.eulerAngles, s = n.scale; var g = "-"
        if let geo = n.geometry { g = "\(type(of: geo)) \(geo.boundingBox)"; if let b = geo as? SCNBox { g += " ch\(b.chamferRadius)" }
            if let m = geo.firstMaterial { let d = m.diffuse.contents; var ds = "\(d.map { String(describing: $0) } ?? "nil")"; if let i = d as? UIImage { ds = "image \(i.size) \(i.scale) \(i.pngData()!.hashValueStable)" }
                g += " mat[\(m.lightingModel.rawValue) \(ds) metal \(m.metalness.contents ?? "nil") rough \(m.roughness.contents ?? "nil") t\(m.transparency) mask\(m.colorBufferWriteMask.rawValue) wd\(m.writesToDepthBuffer) rd\(m.readsFromDepthBuffer) ds\(m.isDoubleSided) wrap\(m.diffuse.wrapT.rawValue)\(m.diffuse.wrapS.rawValue) mul \(m.multiply.contents ?? "nil") tr \(m.diffuse.contentsTransform)]" } }
        say(String(repeating: " ", count: depth) + "\(n.name ?? "_") p\(f(p.x)),\(f(p.y)),\(f(p.z)) e\(f(e.x)),\(f(e.y)),\(f(e.z)) s\(f(s.x)),\(f(s.y)) o\(n.opacity) c\(n.categoryBitMask) r\(n.renderingOrder) h\(n.isHidden) k\(n.constraints?.count ?? 0) a\(n.actionKeys.count) \(g)")
        n.childNodes.forEach { dump($0, depth + 1) }
    }
    static func marker() {
        let all: [(SpeakerKind, SpeakerRole)] = [(.mac, .left), (.tv, .stereo), (.speaker, .subwoofer), (.phone, .effects), (.computer, .right)]
        let scene = SCNScene(); scene.background.contents = UIColor.darkGray; let light = SCNNode(); light.light = SCNLight(); light.light!.type = .omni; light.position = SCNVector3(0, 3, 4); scene.rootNode.addChildNode(light)
        for (i, (kind, role)) in all.enumerated() { let id = SpeakerID.all[i], m = SpeakerMarker(speaker: id); m.node.simdPosition = [Float(i) * 0.95 - 1.9, 0, 0]; scene.rootNode.addChildNode(m.node); say("owner \(SpeakerMarker.speaker(owning: m.node.childNodes[1]) == id) \(SpeakerMarker.speaker(owning: SCNNode()) == nil)")
            m.update(overlay: RoomOverlay(phase: .listening, renders: [id: SpeakerRender(role: role, delaySeconds: 0.0022, gain: 0.69)], kinds: [id: kind]), camera: [0.1, 1.2, 3], time: 12.25, refreshLabel: true) }
        let camera = SCNNode(); camera.camera = SCNCamera(); camera.camera!.fieldOfView = 34; camera.position = SCNVector3(0, 0.6, 4); camera.look(at: SCNVector3(0, 0.25, 0)); scene.rootNode.addChildNode(camera)
        let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); r.scene = scene; r.pointOfView = camera; try! r.snapshot(atTime: 0, with: CGSize(width: 1600, height: 700), antialiasingMode: .multisampling4X).pngData()!.write(to: dir.appending(path: "markers.png"))
    }
    static func messages() async {
        RoomTracker.isSupported = true; let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        let t = RoomTracker(); t.onMessage = { say("msg " + String(decoding: try! enc.encode($0), as: UTF8.self)) }
        func st(_ s: String) { say("\(s): \(t.phase) \(t.tracking) map\(t.mapping.rawValue) locked\(t.locked) int\(t.interrupted) anchors\([SpeakerID.a, .b].map { String(describing: t.anchors[$0]) }) dist\(String(describing: t.distance(to: .a))) ready\(t.isReadyToPlace) pos\(t.position) fwd\(t.forward) notice\(t.roomNotice ?? "-")") }
        func pose(_ x: Float, _ y: Float, _ z: Float, _ angle: Float, _ time: Double, _ tr: RoomTracker.Tracking = .normal) { var m = simd_float4x4(simd_quatf(angle: angle, axis: [0, 1, 0])); m.columns.3 = [x, y, z, 1]; t.update(transform: m, tracking: tr, mapping: .extending, timestamp: time) }
        st("init"); pose(0, 1, 2, 0.3, 1); st("pose")
                t.placeSpeakers(); t.placeSpeaker(.a, at: [-1, 0.7, 0]); t.placeSpeaker(.b, at: t.position)
        st("placed"); say("anchor \(t.speakerAnchors[.a]!.name!) \(t.speakerAnchors[.a]!.transform)  \(t.speakerAnchors[.b]!.transform) \(String(describing: RoomTracker.speaker(for: t.speakerAnchors[.b]!))) \(String(describing: RoomTracker.speaker(for: ARAnchor(name: "x", transform: matrix_identity_float4x4))))")
        pose(0.1, 1, 2, 1, 2); pose(0.2, 1, 2, 1, 2.01); pose(0.2, 1, 2, 1, 2.05, .limited("x")); pose(0.2, 1, 2, 1, 2.1, .notAvailable); t.setLocked(true); pose(0.3, 1, 2, 1, 3); t.setLocked(false)
        var tilt = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])); tilt.columns.3 = [0, 1, 0, 1]; t.update(transform: tilt, tracking: .normal, mapping: .mapped, timestamp: 4); st("tilted")
        t.ingest([ARAnchor(name: "syncspeaker.A", transform: matrix_identity_float4x4)]); st("stranger")
        t.speakerAnchors[.a] = nil; t.ingest([ARAnchor(name: "syncspeaker.A", transform: matrix_identity_float4x4)]); st("ingested"); let cur = t.speakerAnchors[.a]!
        say("sync " + t.leaderSync().map { String(decoding: try! enc.encode($0), as: UTF8.self) }.joined(separator: " ")); t.startListening(); st("listening"); try? await Task.sleep(for: .milliseconds(400)); say("notice " + (t.roomNotice ?? "-"))
        t.sessionWasInterrupted(t.session); st("interrupted"); pose(0, 1, 2, 0, 9); st("recovered"); t.remove([cur]); st("removed"); t.scanMore(); st("more")
        t.phase = .relocalizing; say("sync \(t.leaderSync().count)"); t.placeSpeaker(.a, at: [0, 0, 0]); pose(0, 1, 2, 0, 10); st("relocalized")
        t.phase = .relocalizing; t.anchors = [:]; t.speakerAnchors = [:]; pose(0, 1, 2, 0, 11); st("relocalized empty"); t.ingest([ARAnchor(name: "syncspeaker.A", transform: matrix_identity_float4x4), ARAnchor(name: "syncspeaker.B", transform: tilt)]); st("restored")
        t.session(t.session, didFailWithError: ARError(.cameraUnauthorized)); say("fail \(t.failure ?? "")"); t.session(t.session, didFailWithError: CocoaError(.fileNoSuchFile)); say("fail \(t.failure ?? "")")
        t.scanNewRoom(); st("new"); t.resumeSavedRoom(); st("resume without file")
        let c = LeaderConnection(); say("web \(String(describing: c.webURL))"); func ls(_ s: String) { say("conn \(s): \(String(describing: c.status).prefix(9)) \(c.isConnected) \(c.lastError ?? "-") \(c.current?.name ?? "-") \(c.state?.leaderName.isEmpty == false) \(String(describing: c.webURL))") }
        c.onConnected = { say("onConnected"); c.send(.anchor(.init(speaker: .a, position: [1, 2, 3]))) }
        c.connect(manualHost: "   "); ls("blank"); c.connect(to: .init(name: "Leader", host: "localhost", httpPort: 18200)); ls("connecting"); try? await Task.sleep(for: .seconds(1.6)); ls("up"); say("anchor at leader \(String(describing: c.state?.room.speakers[.a]?.x)) \(c.state?.room.anchored ?? true) \(c.state?.room.tracking ?? "")")
        c.connect(to: .init(name: "Dead", host: "localhost", httpPort: 18999)); try? await Task.sleep(for: .seconds(0.8)); ls("dead"); c.connect(to: .init(name: "Leader", host: "localhost", httpPort: 18200)); try? await Task.sleep(for: .seconds(1.2)); ls("back")
        say("err " + LeaderConnection.describe(URLError(.timedOut), host: nil) + LeaderConnection.describe(URLError(.dnsLookupFailed), host: "x") + LeaderConnection.describe(URLError(.notConnectedToInternet), host: "x") + LeaderConnection.describe(URLError(.badURL), host: "x"))
    }
    static func run() async {
        UIView.setAnimationsEnabled(false); await screens()
        try! log.write(to: dir.appending(path: "log.txt"), atomically: true, encoding: .utf8); try! "done".write(to: dir.appending(path: "done"), atomically: true, encoding: .utf8)
    }
}
extension Data { var hashValueStable: String { var h: UInt64 = 14695981039346656037; for b in self { h = (h ^ UInt64(b)) &* 1099511628211 }; return String(h, radix: 16) } }
