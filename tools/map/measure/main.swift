import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import simd
struct SpeakerID: Equatable { var rawValue: String }
let W = 1920, H = 1440, F = 1430.0, ctx = CIContext(options: [.workingColorSpace: NSNull()])
let K = simd_double3x3([F, 0, 0], [0, F, 0], [960, 720, 1])
@MainActor func target(_ l: String, _ size: CGSize, _ scale: Double, _ mm: CGSize) -> CIImage { let r = ImageRenderer(content: MapTarget(speaker: SpeakerID(rawValue: l), screen: size, pixelsPerPoint: scale, millimeters: mm)!.frame(width: size.width, height: size.height)); r.scale = scale; return CIImage(cgImage: r.cgImage!) }
func view(_ screen: CIImage, mm: CGSize, c: SIMD3<Double>, yaw: Double, roll: Double, blur: Double, light: Double, seed: Int) -> CVPixelBuffer {
  let q = simd_quatd(angle: roll, axis: [0, 0, 1]) * simd_quatd(angle: yaw, axis: [0, 1, 0]) * simd_quatd(angle: -0.3, axis: [1, 0, 0]); let w = mm.width / 2000, h = mm.height / 2000
  func px(_ x: Double, _ y: Double) -> CGPoint { let p = c + q.act([x, y, 0]); return CGPoint(x: 960 + F * p.x / -p.z, y: 720 + F * p.y / -p.z) }
  let f = CIFilter.perspectiveTransform(); f.inputImage = screen.samplingLinear(); f.topLeft = px(-w, h); f.topRight = px(w, h); f.bottomRight = px(w, -h); f.bottomLeft = px(-w, -h)
  let frame = CGRect(x: 0, y: 0, width: W, height: H); let noise = CIFilter.randomGenerator().outputImage!.transformed(by: .init(translationX: Double(seed * 37), y: Double(seed * 91))).applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.05), "inputGVector": CIVector(x: 0.05), "inputBVector": CIVector(x: 0.05), "inputAVector": CIVector(x: 0), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
  let dim = CIFilter.colorControls(); dim.inputImage = f.outputImage!.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.32, blue: 0.3)).cropped(to: frame)); dim.contrast = Float(light)
  let add = CIFilter.additionCompositing(); add.inputImage = noise.cropped(to: frame); add.backgroundImage = dim.outputImage!.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: frame)
  var b: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b); ctx.render(add.outputImage!, to: b!); return b! }
MainActor.assumeIsolated {
  let screens: [(String, CIImage, CGSize)] = [("MacBook Pro 14", target("A", CGSize(width: 1512, height: 982), 2, CGSize(width: 301, height: 196)), CGSize(width: 301, height: 196)), ("MacBook Air 13", target("G", CGSize(width: 1470, height: 956), 2, CGSize(width: 292, height: 190)), CGSize(width: 292, height: 190)), ("27in monitor", target("C", CGSize(width: 1920, height: 1080), 1, CGSize(width: 597, height: 336)), CGSize(width: 597, height: 336))]
  for (name, image, mm) in screens { for yaw in [0.0, 40, 60] { var line = ""; for z in [0.5, 1, 2, 3, 4] { var ok = 0, worst = 0.0; let c = SIMD3(0.1 * z, -0.1 * z, -z)
    for i in 0..<6 { let b = view(image, mm: mm, c: c, yaw: yaw * .pi / 180, roll: i % 2 == 0 ? 0.1 : .pi / 2, blur: [0.6, 1, 1.4][i % 3], light: i < 3 ? 1 : 0.5, seed: i); let s = MarkerSighting.find(in: b, intrinsics: K); if s.count == 1 { ok += 1; worst = max(worst, simd_distance(s[0].center, c) / z) } }
    line += String(format: "  %.1f m: %d/6", z, ok) + (ok > 0 ? String(format: " (%2.0f%%)", worst * 100) : "") }
    print(name.padding(toLength: 15, withPad: " ", startingAt: 0), "from", Int(yaw), "deg:", line) } } }
// Two Macs in one picture.
MainActor.assumeIsolated { let mm = CGSize(width: 301, height: 196); let a = view(target("A", CGSize(width: 1512, height: 982), 2, mm), mm: mm, c: [-0.6, 0, -2], yaw: 0.3, roll: 0, blur: 0.8, light: 1, seed: 1), b = view(target("B", CGSize(width: 1512, height: 982), 2, mm), mm: mm, c: [0.6, 0, -2], yaw: -0.3, roll: 0, blur: 0.8, light: 1, seed: 1)
  let both = CIImage(cvPixelBuffer: a).cropped(to: CGRect(x: 0, y: 0, width: 960, height: 1440)).composited(over: CIImage(cvPixelBuffer: b)); var out: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_32BGRA, nil, &out); ctx.render(both, to: out!); print("two at once:", MarkerSighting.find(in: out!, intrinsics: K).map { "\($0.marker.speaker.rawValue) at \($0.center.x.formatted(.number.precision(.fractionLength(2)))), \($0.center.z.formatted(.number.precision(.fractionLength(2))))" }) }
