import CoreImage.CIFilterBuiltins
import Vision
import simd

/// The target a Mac shows full screen in map mode: a QR code that says which speaker it is and how big it is on the
/// screen. That is enough for the iPhone to work out where the Mac stands from a single picture.
struct MapMarker: Equatable {
    var speaker: SpeakerID
    /// Width of the code on the screen, in meters.
    var size: Double

    /// Black and white squares per side of the code.
    static let modules = 21

    var text: String { String(format: "SYNC:%@:%.1f", speaker.rawValue, size * 1000) }

    init(speaker: SpeakerID, size: Double) {
        self.speaker = speaker
        self.size = size
    }

    init?(text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 3, parts[0] == "SYNC", let millimeters = Double(parts[2]), millimeters > 0 else { return nil }
        self.init(speaker: SpeakerID(rawValue: String(parts[1])), size: millimeters / 1000)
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

/// A marker in one camera picture, in ARKit's camera coordinates: meters, x right, y up, z toward the viewer.
struct MarkerSighting {
    var marker: MapMarker
    /// The middle of the code.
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
        let scale = marker.size * 2 / (simd_length(right) + simd_length(down))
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
/// millimeter but its distance only to within a few percent, so views from different places are combined.
struct MarkerFix {
    private struct View {
        var camera: SIMD3<Double>
        var center: SIMD3<Double>
        var normal: SIMD3<Double>
        /// Inverse covariance of `center`: strong across the line of sight, weak along it.
        var certainty: simd_double3x3
    }

    private var views: [View] = []

    /// The middle of the code.
    private(set) var center = SIMD3<Double>()
    /// Where the screen faces, horizontally.
    private(set) var facing = SIMD3<Double>(0, 0, 1)

    /// `camera` is ARKit's transform of the camera the sighting comes from.
    mutating func add(_ sighting: MarkerSighting, camera: simd_double4x4) {
        func toRoom(_ v: SIMD3<Double>, _ w: Double) -> SIMD3<Double> {
            let p = camera * SIMD4(v, w)
            return SIMD3(p.x, p.y, p.z)
        }
        let eye = toRoom(.zero, 1), seen = toRoom(sighting.center, 1), normal = toRoom(sighting.normal, 0)
        let distance = simd_distance(eye, seen), ray = (seen - eye) / distance
        // The Mac was moved: forget where it was.
        if !views.isEmpty, simd_length(simd_cross(center - eye, ray)) > 0.15 { views = [] }

        // Pictures from the same spot are wrong in the same way, so another one wouldn't help.
        guard !views.contains(where: { simd_distance($0.camera, eye) < 0.08 }) else { return }

        let across = 1 / pow(0.006 + 0.001 * distance, 2)
        let along = 1 / pow(0.1 * distance / max(0.3, -simd_dot(normal, ray)), 2)
        let outer = simd_double3x3(ray * ray.x, ray * ray.y, ray * ray.z)
        views.append(View(camera: eye, center: seen, normal: normal,
                          certainty: across * matrix_identity_double3x3 - (across - along) * outer))

        let total = views.reduce(simd_double3x3()) { $0 + $1.certainty }
        center = total.inverse * views.reduce(SIMD3<Double>()) { $0 + $1.certainty * $1.center }
        let direction = views.reduce(SIMD3<Double>()) { $0 + $1.normal } * SIMD3(1, 0, 1)
        if simd_length(direction) > 0.01 { facing = simd_normalize(direction) }
    }

    /// The middle of the MacBook's base, given that the code is in the middle of its screen.
    func base(of marker: MapMarker) -> SIMD3<Double> {
        center + facing * 0.13 - SIMD3(0, marker.size * 0.72, 0)
    }
}
