import CoreImage.CIFilterBuiltins
import Vision
import simd

/// The target a speaker shows on its screen in map mode: a QR code that says which speaker it is and how big it is on the
/// screen. That is enough for the iPhone to work out where the speaker stands from a single picture.
struct MapMarker: Equatable {
    var speaker: SpeakerID
    /// Width of the code on the screen, in meters. Browsers and TVs can't tell, so the iPhone works it out from several
    /// pictures (see `MarkerFix`).
    var size: Double?

    /// Black and white squares per side of the code.
    static let modules = 21

    var text: String { "SYNC:\(speaker.rawValue):" + (size.map { String(format: "%.1f", $0 * 1000) } ?? "0") }

    init(speaker: SpeakerID, size: Double?) {
        self.speaker = speaker
        self.size = size
    }

    init?(text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 3, parts[0] == "SYNC", let millimeters = Double(parts[2]), millimeters >= 0 else { return nil }
        self.init(speaker: SpeakerID(rawValue: String(parts[1])), size: millimeters > 0 ? millimeters / 1000 : nil)
    }

    /// The code without a border, every square `scale` pixels wide.
    func code(scale: Int = 1) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let image = filter.outputImage else { return nil }
        let code = image.cropped(to: image.extent.insetBy(dx: 1, dy: 1)).samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: Double(scale), y: Double(scale)))
        return CIContext().createCGImage(code, from: code.extent)
    }
}

/// A marker in one camera picture, in ARKit's camera coordinates: x right, y up, z toward the viewer.
struct MarkerSighting {
    var marker: MapMarker
    /// The middle of the code, in code widths.
    var center: SIMD3<Double>
    /// Where the screen faces.
    var normal: SIMD3<Double>

    /// `intrinsics` are the camera's focal lengths and optical center in pixels, as ARKit gives them.
    static func find(in picture: CVPixelBuffer, intrinsics: simd_double3x3) -> [MarkerSighting] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cvPixelBuffer: picture).perform([request])
        let (width, height) = (Double(CVPixelBufferGetWidth(picture)), Double(CVPixelBufferGetHeight(picture)))
        let toRay = intrinsics.inverse
        return (request.results ?? []).compactMap { code in
            guard let marker = code.payloadStringValue.flatMap(MapMarker.init(text:)) else { return nil }
            let corners = [code.topLeft, code.topRight, code.bottomRight, code.bottomLeft].map {
                toRay * SIMD3($0.x * width, (1 - $0.y) * height, 1)
            }
            return MarkerSighting(marker: marker, corners: corners)
        }
    }

    /// `corners` are where the code's corners appear at a distance of 1, going around, with y down.
    init?(marker: MapMarker, corners: [SIMD3<Double>]) {
        // The corners sit at p = center ± right ± down, and corner i is seen at p / depth[i]. The diagonals cross in the
        // middle of the code, which fixes the four depths up to one scale.
        let (a, b, c, d) = (corners[0], corners[1], corners[2], corners[3])
        let sides = simd_double3x3(b, -c, d)
        guard abs(sides.determinant) > 1e-12 else { return nil }
        // a·da + c·dc = b·db + d·dd, with da = 1.
        let depths = sides.inverse * a
        let points = [a, b * depths.x, c * depths.y, d * depths.z]
        guard depths.min() > 0 else { return nil }
        let right = points[1] - points[0], down = points[3] - points[0]
        let scale = 2 / (simd_length(right) + simd_length(down))
        let center = (points[0] + points[1] + points[2] + points[3]) / 4 * scale
        var normal = simd_normalize(simd_cross(right, down))
        if simd_dot(normal, center) > 0 { normal = -normal }
        let toARKit = SIMD3(1.0, -1, -1)
        self.marker = marker
        self.center = center * toARKit
        self.normal = normal * toARKit
    }
}

/// Where one marker is in the room, from all the pictures it was in. A picture gives the direction to a marker to the
/// millimeter but its distance only to within a few percent, so views from different places are combined. That also
/// gives the size of a code that doesn't say it.
struct MarkerFix {
    private struct View {
        var camera: SIMD3<Double>
        /// Toward the middle of the code, as long as the distance in code widths.
        var ray: SIMD3<Double>
        var normal: SIMD3<Double>
    }

    private var views: [View] = []
    private var knownSize: Double?

    /// The middle of the code.
    private(set) var center = SIMD3<Double>()
    /// Width of the code, in meters.
    private(set) var size = 0.15
    /// Where the screen faces, horizontally.
    private(set) var facing = SIMD3<Double>(0, 0, 1)
    /// How far off `center` could be, in meters.
    private(set) var uncertainty = Double.infinity

    /// Whether `center` can be used. A code that doesn't say its size has to be seen from two places first.
    var isPlaced: Bool { !views.isEmpty && (knownSize != nil || uncertainty < 0.1) }

    /// `camera` is ARKit's transform of the camera the sighting comes from.
    mutating func add(_ sighting: MarkerSighting, camera: simd_double4x4) {
        func toRoom(_ v: SIMD3<Double>, _ w: Double) -> SIMD3<Double> {
            let p = camera * SIMD4(v, w)
            return SIMD3(p.x, p.y, p.z)
        }
        let view = View(camera: toRoom(.zero, 1), ray: toRoom(sighting.center, 0), normal: toRoom(sighting.normal, 0))
        if sighting.marker.size != knownSize { (views, knownSize) = ([], sighting.marker.size) }
        // The speaker was moved: forget where it was.
        if isPlaced, miss(view) > 0.15 { views = [] }

        // Pictures from the same spot are wrong in the same way, so another one wouldn't help.
        guard !views.contains(where: { simd_distance($0.camera, view.camera) < 0.08 }) else { return }
        views.append(view)
        solve()
        if !isPlaced, views.contains(where: { miss($0) > 0.15 }) {
            views = [view]
            solve()
        }
        let direction = views.reduce(SIMD3<Double>()) { $0 + $1.normal } * SIMD3(1, 0, 1)
        if simd_length(direction) > 0.01 { facing = simd_normalize(direction) }
    }

    /// How far a view's line of sight passes from the marker.
    private func miss(_ view: View) -> Double { simd_length(simd_cross(center - view.camera, simd_normalize(view.ray))) }

    /// Least squares over the marker's position and size, where every view says `center = camera + ray * size`.
    private mutating func solve() {
        size = knownSize ?? size
        // How far to trust a view depends on its distance, which takes the size.
        for _ in 0..<(knownSize == nil ? 4 : 1) {
            // An unknown size starts out as a wild guess, to be outweighed by the views.
            let trust = knownSize == nil ? 1 : 1e12
            var sums = simd_double4x4(diagonal: SIMD4(0, 0, 0, trust)), values = SIMD4(0, 0, 0, trust * (knownSize ?? 0.15))
            for view in views {
                let distance = simd_length(view.ray) * size, direction = simd_normalize(view.ray)
                // Strong across the line of sight, weak along it.
                let across = 1 / pow(0.006 + 0.001 * distance, 2)
                let along = 1 / pow(0.1 * distance / max(0.3, -simd_dot(view.normal, direction)), 2)
                let outer = simd_double3x3(direction * direction.x, direction * direction.y, direction * direction.z)
                let certainty = across * matrix_identity_double3x3 - (across - along) * outer
                let ray = certainty * view.ray, camera = certainty * view.camera
                for i in 0..<3 { sums[i] += SIMD4(certainty[i], -ray[i]) }
                sums[3] += SIMD4(-ray, simd_dot(view.ray, ray))
                values += SIMD4(camera, -simd_dot(ray, view.camera))
            }
            let spread = sums.inverse, solution = spread * values
            center = SIMD3(solution.x, solution.y, solution.z)
            size = knownSize ?? min(3, max(0.01, solution.w))
            uncertainty = sqrt(max(0, spread[0].x + spread[1].y + spread[2].z))
        }
    }

    /// Where the speaker is, given that the code is in the middle of its screen.
    func position(of kind: SpeakerKind) -> SIMD3<Double> {
        // A laptop's speakers are in front of its screen and below it.
        kind == .mac || kind == .computer ? center + facing * 0.13 - SIMD3(0, size * 0.72, 0) : center
    }
}
