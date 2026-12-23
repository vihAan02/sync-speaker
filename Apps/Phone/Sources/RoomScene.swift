import ARKit
import SceneKit
import UIKit

/// SceneKit content for the room map: reconstructed surfaces colored by what ARKit thinks they are.
/// Everything here is touched from SceneKit's render queue.
enum RoomScene {
    static let surfaceCategory = 1 << 1
    static let markerCategory = 1 << 2
    static let surfaceName = "room.surface"

    /// Colors by `ARMeshClassification` raw value: none, wall, floor, ceiling, table, seat, window, door.
    static let classColors: [UIColor] = [
        UIColor(white: 0.9, alpha: 1),
        UIColor(red: 0.32, green: 0.66, blue: 1.00, alpha: 1),
        UIColor(red: 0.38, green: 0.75, blue: 0.45, alpha: 1),
        UIColor(red: 0.66, green: 0.55, blue: 0.98, alpha: 1),
        UIColor(red: 1.00, green: 0.60, blue: 0.04, alpha: 1),
        UIColor(red: 0.96, green: 0.45, blue: 0.71, alpha: 1),
        UIColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1),
        UIColor(red: 0.98, green: 0.80, blue: 0.08, alpha: 1),
    ]

    static let wallColor = classColors[1], floorColor = classColors[2], tableColor = classColors[4]

    private static let fills = classColors.map { surfaceMaterial($0.withAlphaComponent(0.28), lines: false) }
    private static let wires = classColors.map { surfaceMaterial($0.withAlphaComponent(0.85), lines: true) }
    private static let planes = [
        surfaceMaterial(floorColor.withAlphaComponent(0.35), lines: false),
        surfaceMaterial(wallColor.withAlphaComponent(0.35), lines: false),
    ]

    /// Blue on the left, orange on the right, violet for the special parts.
    static func color(for role: SpeakerRole) -> UIColor {
        switch role {
        case .left, .sideLeft, .backLeft: classColors[1]
        case .right, .sideRight, .backRight: classColors[4]
        case .subwoofer, .effects, .band: classColors[3]
        case .stereo, .mono, .center: UIColor(white: 0.85, alpha: 1)
        }
    }

    private static func surfaceMaterial(_ color: UIColor, lines: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.isDoubleSided = true
        material.fillMode = lines ? .lines : .fill
        // Translucent overlay: don't hide the speaker markers behind walls or desks.
        material.writesToDepthBuffer = false
        return material
    }

    static func planeMaterial(vertical: Bool) -> SCNMaterial {
        planes[vertical ? 1 : 0]
    }

    static func setSurfaceOpacity(_ opacity: CGFloat) {
        for material in fills + wires + planes { material.transparency = opacity }
    }

    /// A filled surface plus, for meshes, a wireframe copy on top.
    static func surfaceNode(geometry: SCNGeometry) -> SCNNode {
        let node = SCNNode(geometry: geometry)
        node.name = surfaceName
        node.categoryBitMask = surfaceCategory
        node.renderingOrder = -1
        if !(geometry is ARSCNPlaneGeometry) {
            let wire = SCNNode(geometry: wireframe(of: geometry))
            wire.categoryBitMask = surfaceCategory
            wire.renderingOrder = -1
            node.addChildNode(wire)
        }
        return node
    }

    static func update(surface node: SCNNode, geometry: SCNGeometry) {
        node.geometry = geometry
        node.childNodes.first?.geometry = wireframe(of: geometry)
    }

    private static func wireframe(of geometry: SCNGeometry) -> SCNGeometry {
        let copy = SCNGeometry(sources: geometry.sources, elements: geometry.elements)
        copy.materials = geometry.materials.compactMap { fill in fills.firstIndex(of: fill).map { wires[$0] } }
        return copy
    }

    /// Copies an ARKit mesh (its buffers are reused between updates) into a geometry with one element per class.
    static func geometry(for mesh: ARMeshGeometry) -> SCNGeometry {
        let vertices = mesh.vertices
        let vertexData = Data(bytes: vertices.buffer.contents().advanced(by: vertices.offset),
                              count: vertices.stride * vertices.count)
        let source = SCNGeometrySource(data: vertexData, semantic: .vertex, vectorCount: vertices.count,
                                       usesFloatComponents: true, componentsPerVector: 3,
                                       bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                                       dataStride: vertices.stride)

        let faces = mesh.faces
        guard faces.bytesPerIndex == MemoryLayout<UInt32>.size, faces.indexCountPerPrimitive == 3 else {
            return SCNGeometry(sources: [source], elements: [])
        }
        let indexBase = faces.buffer.contents()
        var byClass: [Int: [UInt32]] = [:]
        let classification = mesh.classification.flatMap { $0.count == faces.count ? $0 : nil }
        for face in 0..<faces.count {
            var kind = 0
            if let classification {
                let raw = classification.buffer.contents()
                    .loadUnaligned(fromByteOffset: classification.offset + face * classification.stride, as: UInt8.self)
                kind = Int(raw) < classColors.count ? Int(raw) : 0
            }
            for corner in 0..<3 {
                byClass[kind, default: []].append(
                    indexBase.loadUnaligned(fromByteOffset: (face * 3 + corner) * 4, as: UInt32.self))
            }
        }

        let kinds = byClass.keys.sorted()
        let elements = kinds.map { kind in
            byClass[kind]!.withUnsafeBytes { bytes in
                SCNGeometryElement(data: Data(bytes), primitiveType: .triangles,
                                   primitiveCount: bytes.count / 12, bytesPerIndex: 4)
            }
        }
        let geometry = SCNGeometry(sources: [source], elements: elements)
        geometry.materials = kinds.map { fills[$0] }
        return geometry
    }
}

/// A placed speaker: a virtual MacBook, TV or speaker box, with a floating badge, sound waves and a path to the listener.
final class SpeakerMarker {
    let speaker: SpeakerID
    let node = SCNNode()
    private let model = SCNNode()
    private let badge = SCNNode()
    private let waves = SCNNode()
    private let path = SCNNode()
    private let waveMaterial = SCNMaterial()
    private let pathMaterial = SCNMaterial()
    private var kind: SpeakerKind?
    private var label = ""
    private var tint = UIColor.white

    private static let prefix = "marker."

    init(speaker: SpeakerID) {
        self.speaker = speaker
        node.name = Self.prefix + speaker.rawValue
        node.addChildNode(model)
        buildBadge()
        buildWaves()
        buildPath()
    }

    static func speaker(owning node: SCNNode) -> SpeakerID? {
        var current: SCNNode? = node
        while let candidate = current {
            if let speaker = SpeakerID(name: candidate.name, prefix: prefix) { return speaker }
            current = candidate.parent
        }
        return nil
    }

    func appear() {
        model.scale = SCNVector3(0.01, 0.01, 0.01)
        let grow = SCNAction.scale(to: 1, duration: 0.35)
        grow.timingMode = .easeOut
        model.runAction(grow)
    }

    func update(overlay: RoomOverlay, camera: SIMD3<Float>, time: TimeInterval, refreshLabel: Bool) {
        let distance = simd_distance(node.simdWorldPosition.ground, camera.ground)
        let render = overlay.renders[speaker]
        let listening = overlay.phase == .listening
        let newKind = overlay.kinds[speaker] ?? kind ?? .mac
        if newKind != kind {
            kind = newKind
            buildModel(newKind)
        }

        let newTint: UIColor = switch (overlay.phase, render?.role) {
        case (.listening, let role?): RoomScene.color(for: role)
        case (.placing, _) where overlay.selected == speaker: RoomScene.floorColor
        default: .white
        }
        if newTint != tint {
            tint = newTint
            waveMaterial.diffuse.contents = tint
            pathMaterial.multiply.contents = tint
        }

        if refreshLabel {
            var chip: String?
            var detail = String(format: "%.2f m away", distance)
            if listening, let render {
                chip = render.role.shortName
                let db = 20 * log10(max(render.gain, 0.001))
                detail = String(format: "%.2f m · %.1f ms · %+.1f dB", distance, render.delaySeconds * 1000, db)
            } else if overlay.phase == .placing {
                chip = overlay.selected == speaker ? "Selected" : "Placed"
            }
            let text = [chip ?? "", detail].joined(separator: "|")
            if text != label {
                label = text
                let image = Self.badgeImage(title: "Speaker \(speaker.rawValue)", chip: chip,
                                            chipColor: tint == .white ? UIColor(white: 0.88, alpha: 1) : tint, detail: detail)
                badge.geometry?.firstMaterial?.diffuse.contents = image
            }
        }

        // Sound travels from the speaker toward the listener's chest, just below the phone.
        let listener = camera - SIMD3(0, 0.3, 0)
        waves.isHidden = !listening
        path.isHidden = !(listening && overlay.following) || distance < 0.3
        if listening {
            waves.simdLook(at: listener, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            waves.opacity = CGFloat(0.35 + 0.65 * (render?.gain ?? 1))
        }
        if !path.isHidden {
            let start = SIMD3<Float>(0, 0.02, 0)
            let end = node.simdConvertPosition(listener, from: nil)
            let span = end - start
            let length = simd_length(span)
            path.simdPosition = (start + end) / 2
            path.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: span / length)
            path.simdScale = SIMD3(1, length, 1)
            // Dashes flow toward the listener, eight per meter.
            var transform = SCNMatrix4Identity
            transform.m22 = length * 8
            transform.m42 = Float(time.truncatingRemainder(dividingBy: 1000) * 1.5)
            pathMaterial.diffuse.contentsTransform = transform
        }
    }

    // MARK: Building

    private func buildModel(_ kind: SpeakerKind) {
        model.childNodes.forEach { $0.removeFromParentNode() }
        func solid(white: CGFloat, roughness: CGFloat) -> SCNMaterial {
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = UIColor(white: white, alpha: 1)
            material.roughness.contents = roughness
            return material
        }
        let aluminium = solid(white: 0.84, roughness: 0.35)
        aluminium.metalness.contents = 0.75
        aluminium.transparency = 0.85
        let dark = solid(white: 0.12, roughness: 0.6)
        let screen = SCNMaterial()
        screen.lightingModel = .constant
        screen.diffuse.contents = Self.screenImage(speaker: speaker)
        let invisible = SCNMaterial()
        invisible.colorBufferWriteMask = []
        invisible.writesToDepthBuffer = false

        @discardableResult
        func add(_ geometry: SCNGeometry?, _ material: SCNMaterial?, to parent: SCNNode, y: Float, z: Float) -> SCNNode {
            let part = SCNNode(geometry: geometry)
            geometry?.firstMaterial = material
            part.position = SCNVector3(0, y, z)
            part.categoryBitMask = RoomScene.markerCategory
            parent.addChildNode(part)
            return part
        }
        // In meters. The front faces +Z, toward the person who placed it.
        guard kind == .mac || kind == .computer else {
            let (width, height, depth): (CGFloat, CGFloat, CGFloat) = switch kind {
            case .tv: (0.8, 0.48, 0.03)
            case .phone, .tablet: (0.09, 0.17, 0.01)
            default: (0.2, 0.3, 0.18)
            }
            badge.position.y = Float(height) + 0.12
            add(SCNBox(width: width, height: height, length: depth, chamferRadius: 0.004), dark, to: model, y: Float(height / 2), z: 0)
            let face = min(width, height * 560 / 360) * 0.9
            add(SCNPlane(width: face, height: face * 360 / 560), screen, to: model, y: Float(height / 2), z: Float(depth / 2) + 0.001)
            // Invisible, slightly larger box so the marker is easy to tap.
            add(SCNBox(width: width + 0.08, height: height + 0.08, length: depth + 0.08, chamferRadius: 0), invisible, to: model,
                y: Float(height / 2), z: 0)
            return
        }
        // MacBook Air proportions.
        badge.position.y = 0.36
        add(SCNBox(width: 0.304, height: 0.012, length: 0.215, chamferRadius: 0.004), aluminium, to: model, y: 0.006, z: 0)
        add(SCNBox(width: 0.27, height: 0.001, length: 0.095, chamferRadius: 0.002), dark, to: model, y: 0.0125, z: -0.03)
        add(SCNBox(width: 0.125, height: 0.001, length: 0.075, chamferRadius: 0.003), dark, to: model, y: 0.0125, z: 0.06)
            .opacity = 0.5
        let hinge = add(nil, nil, to: model, y: 0.012, z: -0.105)
        hinge.eulerAngles.x = -0.3
        add(SCNBox(width: 0.304, height: 0.205, length: 0.006, chamferRadius: 0.003), aluminium, to: hinge, y: 0.1025, z: 0)
        add(SCNPlane(width: 0.28, height: 0.18), screen, to: hinge, y: 0.1025, z: 0.0035)
        add(SCNBox(width: 0.36, height: 0.26, length: 0.28, chamferRadius: 0), invisible, to: model, y: 0.12, z: 0)
    }

    private func buildBadge() {
        let plane = SCNPlane(width: 0.34, height: 0.34 * 200 / 560)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.readsFromDepthBuffer = false
        plane.firstMaterial = material
        badge.geometry = plane
        badge.renderingOrder = 10
        badge.constraints = [SCNBillboardConstraint()]
        node.addChildNode(badge)
    }

    private func buildWaves() {
        waveMaterial.lightingModel = .constant
        waveMaterial.diffuse.contents = tint
        waveMaterial.writesToDepthBuffer = false
        waves.position = SCNVector3(0, 0.11, 0)
        let travel = 1.6
        for index in 0..<3 {
            let torus = SCNTorus(ringRadius: 0.1, pipeRadius: 0.003)
            torus.firstMaterial = waveMaterial
            let ring = SCNNode(geometry: torus)
            ring.eulerAngles.x = .pi / 2 // face the listener along the parent's -Z
            ring.opacity = 0
            let pulse = SCNAction.sequence([
                .run { ring in
                    ring.opacity = 0.9
                    ring.scale = SCNVector3(0.4, 0.4, 0.4)
                    ring.position = SCNVector3Zero
                },
                .group([
                    .scale(to: 2.2, duration: travel),
                    .fadeOut(duration: travel),
                    .move(to: SCNVector3(0, 0, -0.9), duration: travel),
                ]),
            ])
            ring.runAction(.sequence([.wait(duration: Double(index) * travel / 3), .repeatForever(pulse)]))
            waves.addChildNode(ring)
        }
        waves.isHidden = true
        node.addChildNode(waves)
    }

    private func buildPath() {
        let cylinder = SCNCylinder(radius: 0.0035, height: 1)
        pathMaterial.lightingModel = .constant
        pathMaterial.diffuse.contents = Self.dashImage
        pathMaterial.diffuse.wrapT = .repeat
        pathMaterial.diffuse.wrapS = .repeat
        pathMaterial.multiply.contents = tint
        pathMaterial.writesToDepthBuffer = false
        cylinder.firstMaterial = pathMaterial
        path.geometry = cylinder
        path.isHidden = true
        node.addChildNode(path)
    }

    // MARK: Images

    private static let ink = UIColor(red: 0.04, green: 0.12, blue: 0.29, alpha: 1)

    private static let dashImage = image(width: 4, height: 32, scale: 1) { _ in
        UIColor.white.setFill()
        UIRectFill(CGRect(x: 0, y: 0, width: 4, height: 18))
    }

    private static func screenImage(speaker: SpeakerID) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 560, height: 360)).image { context in
            UIColor(red: 0.91, green: 0.95, blue: 0.99, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 560, height: 360))
            let letter = text(speaker.rawValue, .systemFont(ofSize: 220, weight: .bold))
            letter.draw(at: CGPoint(x: (560 - letter.size().width) / 2, y: (360 - letter.size().height) / 2 - 16))
            let caption = text("SyncSpeaker", .systemFont(ofSize: 30, weight: .medium), ink.withAlphaComponent(0.6))
            caption.draw(at: CGPoint(x: (560 - caption.size().width) / 2, y: 360 - 64))
        }
    }

    private static func badgeImage(title: String, chip: String?, chipColor: UIColor, detail: String) -> UIImage {
        image(width: 560, height: 200, scale: 2) { bounds in
            UIColor(white: 1, alpha: 0.92).setFill()
            UIBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), cornerRadius: 40).fill()
            text(title, .systemFont(ofSize: 58, weight: .semibold)).draw(at: CGPoint(x: 36, y: 26))
            if let chip {
                let chip = text(chip, .systemFont(ofSize: 38, weight: .bold), .black)
                let size = chip.size()
                let rect = CGRect(x: bounds.width - 36 - size.width - 40, y: 34, width: size.width + 40, height: 64)
                chipColor.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 32).fill()
                chip.draw(at: CGPoint(x: rect.minX + 20, y: rect.midY - size.height / 2))
            }
            // Long readings shrink to stay on the badge.
            func reading(_ size: CGFloat) -> NSAttributedString {
                text(detail, .monospacedDigitSystemFont(ofSize: size, weight: .medium), ink.withAlphaComponent(0.75))
            }
            let room = bounds.width - 72
            reading(40 * min(1, room / reading(40).size().width)).draw(at: CGPoint(x: 36, y: 120))
        }
    }

    private static func image(width: CGFloat, height: CGFloat, scale: CGFloat, draw: (CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in draw(bounds) }
    }

    private static func text(_ string: String, _ font: UIFont, _ color: UIColor = ink) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    }
}
