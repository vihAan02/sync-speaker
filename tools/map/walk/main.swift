// Walks a simulated iPhone camera past the codes exactly as the real page and the real Mac app draw them, and lets the app's own
// code (MapMarker.swift) work out where each one is. Codes from browsers and TVs don't say how large they are.
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import simd

let W = 1920, H = 1440, F = 1430.0 // an iPhone's wide camera as ARKit delivers it
let context = CIContext(options: [.workingColorSpace: NSNull()]), K = simd_double3x3([F, 0, 0], [0, F, 0], [960, 720, 1])
struct Rng { var s: UInt64; mutating func u() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) }; mutating func n() -> Double { (u() + u() + u() + u() - 2) * 1.73 } }

/// What the camera sees of a screen at the origin that faces +z, turned and leaning back a little.
func picture(_ screen: CIImage, _ size: CGSize, turn: simd_quatd, camera: simd_double4x4, seed: Int) -> CVPixelBuffer {
  let inverse = camera.inverse, frame = CGRect(x: 0, y: 0, width: W, height: H), (w, h) = (size.width / 2, size.height / 2)
  func px(_ x: Double, _ y: Double) -> CGPoint { let p = inverse * SIMD4(turn.act([x, y, 0]), 1); return CGPoint(x: 960 + F * p.x / -p.z, y: 720 + F * p.y / -p.z) }
  let f = CIFilter.perspectiveTransform(); f.inputImage = screen.samplingLinear(); (f.topLeft, f.topRight, f.bottomRight, f.bottomLeft) = (px(-w, h), px(w, h), px(w, -h), px(-w, -h))
  let noise = CIFilter.randomGenerator().outputImage!.transformed(by: .init(translationX: Double(seed * 37), y: Double(seed * 91))).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.05), "inputGVector": CIVector(x: 0.05), "inputBVector": CIVector(x: 0.05), "inputAVector": CIVector(x: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
  let add = CIFilter.additionCompositing(); add.inputImage = noise.cropped(to: frame)
  add.backgroundImage = f.outputImage!.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.32, blue: 0.3)).cropped(to: frame)).clampedToExtent().applyingGaussianBlur(sigma: 1).cropped(to: frame)
  var b: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b); context.render(add.outputImage!, to: b!); return b! }

func camera(_ eye: SIMD3<Double>, aim: SIMD3<Double>) -> simd_double4x4 { let z = simd_normalize(eye - aim), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x); return simd_double4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(eye, 1)) }
func save(_ b: CVPixelBuffer, _ file: String) { let c = context.createCGImage(CIImage(cvPixelBuffer: b), from: CGRect(x: 0, y: 0, width: W, height: H))!; try! NSBitmapImageRep(cgImage: c).representation(using: .jpeg, properties: [.compressionFactor: 0.8])!.write(to: URL(fileURLWithPath: file)) }

struct Screen { var name: String, image: CIImage, size: CGSize, distance: Double, code: Double }
@MainActor func macTarget(_ letter: String, _ size: CGSize, _ scale: Double, _ mm: CGSize?) -> CIImage { let r = ImageRenderer(content: MapTarget(speaker: SpeakerID(rawValue: letter), screen: size, pixelsPerPoint: scale, millimeters: mm)!.frame(width: size.width, height: size.height)); r.scale = scale; return CIImage(cgImage: r.cgImage!) }
func page(_ n: String) -> CIImage { CIImage(contentsOf: URL(fileURLWithPath: "pages/\(n).png"))! }

MainActor.assumeIsolated {
  let tv55 = CGSize(width: 1.210, height: 0.681)
  let screens = [
    Screen(name: "MacBook (size known)", image: macTarget("A", CGSize(width: 1512, height: 982), 2, CGSize(width: 301, height: 196)), size: CGSize(width: 0.301, height: 0.196), distance: 1.5, code: 0),
    Screen(name: "55\" TV on a Mac", image: macTarget("C", CGSize(width: 1920, height: 1080), 1, nil), size: tv55, distance: 2.5, code: 0),
    Screen(name: "55\" smart TV, browser", image: page("tv"), size: tv55, distance: 2.5, code: 0),
    Screen(name: "iPad, browser", image: page("tablet"), size: CGSize(width: 0.2352, height: 0.1634), distance: 1.2, code: 0),
    Screen(name: "iPhone, browser", image: page("phone"), size: CGSize(width: 0.0651, height: 0.1411), distance: 0.6, code: 0),
  ]
  let lock = NSLock(); var failed = false
  print("Walk past at the distance below, 60 cm to each side, a picture every 8 cm. 6 walks each; position noise 4 mm.\n")
  print("screen                    distance   placed after     position error (average / worst)   size error   facing error")
  for (n, s) in screens.enumerated() {
    var rows: [(step: Double, error: Double, size: Double, facing: Double)] = []
    DispatchQueue.concurrentPerform(iterations: 6) { run in
      var fix = MarkerFix(), r = Rng(s: UInt64(run * 131 + n * 17 + 7)), placedAt = Double.infinity, width = 0.0
      let yaw = [0, 0.35, -0.35][run % 3], turn = simd_quatd(angle: yaw, axis: [0, 1, 0]) * simd_quatd(angle: s.name.contains("TV") ? 0 : -0.25, axis: [1, 0, 0])
      for k in 0...15 { let x = -0.6 + 0.08 * Double(k), eye = SIMD3(x, 0.25, s.distance), cam = camera(eye, aim: SIMD3(0.08 * r.n(), 0.06 * r.n(), 0))
        let b = picture(s.image, s.size, turn: turn, camera: cam, seed: run * 100 + k); if run == 1, k == 3 { save(b, "pages/camera-\(n).jpg") }
        guard let seen = MarkerSighting.find(in: b, intrinsics: K).first else { continue }
        var noisy = cam; noisy.columns.3 += SIMD4(r.n(), r.n(), r.n(), 0) * 0.004; fix.add(seen, camera: noisy); if fix.isPlaced, placedAt == .infinity { placedAt = 0.08 * Double(k) } }
      // The code's true width, measured in the screenshot itself.
      width = trueWidth(s); let facing = abs(atan2(fix.facing.x, fix.facing.z) - yaw) * 180 / .pi
      lock.withLock { rows.append((placedAt, simd_length(fix.center * SIMD3(1, 0, 1)), abs(fix.size / width - 1), facing)) } }
    let e = rows.map(\.error), ok = e.max()! < 0.05 && rows.allSatisfy { $0.step < 1.2 }; failed = failed || !ok
    print(s.name.padding(toLength: 26, withPad: " ", startingAt: 0) + String(format: "%.1f m      %2.0f-%2.0f cm walked   %4.1f / %4.1f cm                       %4.1f %%        %4.1f°  %@", s.distance, rows.map(\.step).min()! * 100, rows.map(\.step).max()! * 100, e.reduce(0, +) / 6 * 100, e.max()! * 100, rows.map(\.size).max()! * 100, rows.map(\.facing).max()!, ok ? "ok" : "FAIL")) }
  print("\nHow far away a code can be read (of 12 pictures: 3 angles up to 35°, 4 noise patterns)")
  for (n, s) in screens.enumerated() { let line = (n < 1 ? [1, 1.5, 2, 2.5, 3] : n < 3 ? [2, 3, 4, 5, 6] : n == 3 ? [0.75, 1, 1.5, 2, 2.5] : [0.4, 0.6, 0.8, 1, 1.3]).map { d in
      let hits = (0..<12).count { i in let yaw = [0, 0.3, 0.6][i % 3]; return !MarkerSighting.find(in: picture(s.image, s.size, turn: simd_quatd(angle: yaw, axis: [0, 1, 0]), camera: camera([0.05 * d, 0.1 * d, d], aim: [0.02, 0.01, 0]), seed: i + 1000), intrinsics: K).isEmpty }
      return String(format: "%4.2f m: %2d", d, hits) }
    print(s.name.padding(toLength: 26, withPad: " ", startingAt: 0) + line.joined(separator: "   ")) }
  exit(failed ? 1 : 0) }

func trueWidth(_ s: Screen) -> Double { let w = Int(s.image.extent.width), h = Int(s.image.extent.height); var px = [UInt8](repeating: 0, count: w * 4); let sq = codeRow(s); context.render(s.image, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: 0, y: sq, width: w, height: 1), format: .RGBA8, colorSpace: nil)
  let dark = (w * 15 / 100..<w * 85 / 100).filter { px[$0 * 4] < 60 }; _ = h; return Double(dark.last! - dark.first! + 1) / Double(w) * s.size.width }
/// A row through the top edge of the code, where its two finder squares span the full width.
func codeRow(_ s: Screen) -> Int { let w = Int(s.image.extent.width), h = Int(s.image.extent.height); var px = [UInt8](repeating: 0, count: w * h * 4); context.render(s.image, toBitmap: &px, rowBytes: w * 4, bounds: s.image.extent, format: .RGBA8, colorSpace: nil)
  for y in 0..<h { let dark = (w * 15 / 100..<w * 85 / 100).filter { px[(y * w + $0) * 4] < 60 }; if let a = dark.first, let b = dark.last, abs((a + b) / 2 - w / 2) < w / 60, b - a > w * 3 / 10, Double(dark.count) > Double(b - a) * 0.6 { return h - 1 - y - 2 } }; return h / 2 }
