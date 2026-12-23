import CoreImage
import Testing
import simd
@testable import SyncSpeaker

@Suite struct MapMarkerTests {
    private let marker = MapMarker(speaker: SpeakerID(rawValue: "B"), size: 0.1554)

    @Test func codeSaysWhichSpeakerAndHowBig() {
        #expect(marker.text == "SYNC:B:155.4")
        #expect(MapMarker(text: marker.text) == marker)
        // A browser or TV can't tell how big it is.
        #expect(MapMarker(speaker: .b, size: nil).text == "SYNC:B:0")
        #expect(MapMarker(text: "SYNC:B:0") == MapMarker(speaker: .b, size: nil))
        for other in ["https://example.com", "SYNC:B", "SYNC:B:zero", "SYNC:B:-5", "SYNC:B:155:1", ""] {
            #expect(MapMarker(text: other) == nil)
        }
    }

    @Test func codeSizeStaysTheSame() {
        // The size on the screen is worked out before the code is made.
        for speaker in SpeakerID.all {
            for size in [nil, 0.05, 0.1554, 0.98765] {
                #expect(MapMarker(speaker: speaker, size: size).code()?.width == MapMarker.modules)
            }
        }
    }

    @Test func cornersGiveThePose() throws {
        let center = SIMD3(0.3, -0.2, -2.1), turned = simd_quatd(angle: 0.6, axis: [0, 1, 0]) * simd_quatd(angle: -0.3, axis: [1, 0, 0])
        let half = 0.1554 / 2
        let corners = [(-half, half), (half, half), (half, -half), (-half, -half)].map { x, y in
            let p = center + turned.act([x, y, 0])
            return SIMD3(p.x / -p.z, -p.y / -p.z, 1)
        }
        let sighting = try #require(MarkerSighting(marker: marker, corners: corners))
        #expect(simd_distance(sighting.center * 0.1554, center) < 1e-9)
        #expect(simd_distance(sighting.normal, turned.act([0, 0, 1])) < 1e-9)
    }

    @Test func findsTheCodeInAPicture() throws {
        // Straight ahead at 1 m: 1000 pixels per meter, the code's middle 200 pixels right of and 100 above the optical center.
        let marker = MapMarker(speaker: marker.speaker, size: 0.147), side = 147.0
        let code = CIImage(cgImage: try #require(marker.code(scale: 7)))
            .transformed(by: CGAffineTransform(translationX: 960 + 200 - side / 2, y: 720 + 100 - side / 2))
        var picture: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1440, kCVPixelFormatType_32BGRA, nil, &picture)
        let buffer = try #require(picture)
        CIContext().render(code.composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1440))), to: buffer)

        let found = MarkerSighting.find(in: buffer, intrinsics: simd_double3x3([1000, 0, 0], [0, 1000, 0], [960, 720, 1]))
        #expect(found.map(\.marker) == [marker])
        #expect(simd_distance(try #require(found.first).center * 0.147, [0.2, 0.1, -1]) < 0.03)
    }

    @Test func viewsFromDifferentPlacesFixTheDistance() {
        // Every picture gets the distance wrong by 10 %, but the direction right.
        let target = SIMD3(0.4, 0.2, -1.5)
        var fix = MarkerFix()
        for step in 0...10 {
            let eye = SIMD3(-0.5 + 0.1 * Double(step), 0.3, 0.5)
            fix.add(sighting(at: eye + (target - eye) * (step % 2 == 0 ? 1.1 : 1.07), from: eye), camera: camera(at: eye))
        }
        #expect(simd_distance(fix.center, target) < 0.03)
        #expect(simd_distance(fix.facing, [0, 0, 1]) < 0.01)
    }

    @Test func movedMacIsFoundAgain() {
        var fix = MarkerFix()
        for x in [-0.4, 0, 0.4] { fix.add(sighting(at: [0, 0, -2], from: [x, 0, 0]), camera: camera(at: [x, 0, 0])) }
        fix.add(sighting(at: [1, 0, -2], from: [0.6, 0, 0]), camera: camera(at: [0.6, 0, 0]))
        #expect(simd_distance(fix.center, [1, 0, -2]) < 1e-9)
    }

    /// A TV or browser speaker: the code doesn't say how big it is, so only several viewpoints tell where it is.
    @Test(arguments: [0.06, 0.14, 0.6]) func codeWithoutASizeIsPlacedOnceSeenFromTwoSides(size: Double) {
        let target = SIMD3(0.4, 0.2, -1.5), unsized = MapMarker(speaker: marker.speaker, size: nil)
        var fix = MarkerFix()
        fix.add(sighting(at: target, from: [0, 0.3, 0], width: size, as: unsized), camera: camera(at: [0, 0.3, 0]))
        #expect(!fix.isPlaced)
        // Pictures from the same spot say nothing new.
        fix.add(sighting(at: target, from: [0.02, 0.3, 0], width: size, as: unsized), camera: camera(at: [0.02, 0.3, 0]))
        #expect(!fix.isPlaced)
        for x in [0.2, 0.4, 0.6] {
            fix.add(sighting(at: target, from: [x, 0.3, 0], width: size, as: unsized), camera: camera(at: [x, 0.3, 0]))
        }
        #expect(fix.isPlaced)
        #expect(simd_distance(fix.center, target) < 0.02)
        #expect(abs(fix.size / size - 1) < 0.02)
    }

    @Test func movedPhoneIsFoundAgain() {
        let unsized = MapMarker(speaker: marker.speaker, size: nil)
        var fix = MarkerFix()
        func walk(past point: SIMD3<Double>) {
            for x in [-0.4, -0.2, 0, 0.2, 0.4] {
                let eye = point + SIMD3(x, 0, 0.8)
                fix.add(sighting(at: point, from: eye, width: 0.06, as: unsized), camera: camera(at: eye))
            }
        }
        for point in [SIMD3<Double>(0, 0, -2), [1, 0.5, -1]] {
            walk(past: point)
            #expect(fix.isPlaced)
            #expect(simd_distance(fix.center, point) < 0.02)
        }
    }

    @Test func laptopSpeakerIsBelowItsScreenAndATVIsItsScreen() {
        var fix = MarkerFix()
        fix.add(sighting(at: [0, 1, -2], from: [0, 1, 0]), camera: camera(at: [0, 1, 0]))
        #expect(simd_distance(fix.position(of: .mac), [0, 1 - 0.1554 * 0.72, -2 + 0.13]) < 1e-6)
        for kind in [SpeakerKind.tv, .phone, .tablet] { #expect(simd_distance(fix.position(of: kind), [0, 1, -2]) < 1e-6) }
    }

    private func camera(at eye: SIMD3<Double>) -> simd_double4x4 {
        var transform = matrix_identity_double4x4
        transform.columns.3 = SIMD4(eye, 1)
        return transform
    }

    /// A code at `point` in the room that faces +z, seen by an unturned camera.
    private func sighting(at point: SIMD3<Double>, from eye: SIMD3<Double>, width: Double = 0.1554, as marker: MapMarker? = nil) -> MarkerSighting {
        let half = width / 2
        return MarkerSighting(marker: marker ?? self.marker, corners: [(-half, half), (half, half), (half, -half), (-half, -half)].map { x, y in
            let p = point + SIMD3(x, y, 0) - eye
            return SIMD3(p.x / -p.z, -p.y / -p.z, 1)
        })!
    }
}
