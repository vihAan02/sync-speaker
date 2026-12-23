import ARKit
import CoreImage.CIFilterBuiltins
import UIKit
let W = 1920, H = 1440, F = 1430.0, ctx = CIContext(options: [.workingColorSpace: NSNull()]); let K = simd_float3x3([Float(F), 0, 0], [0, Float(F), 0], [960, 720, 1]); var bad = 0
func check(_ n: String, _ ok: Bool, _ v: Any = "") { if !ok { bad += 1 }; print(ok ? "ok  " : "FAIL", n, v) }
struct Mac { var id: SpeakerID, base: SIMD3<Double>, turn: Double, image: CIImage, w: Double, h: Double, flat = false
  // MacBook geometry: hinge 10.75 cm behind the middle of the base, screen tilted back by 0.3 rad, its middle about 10.5 cm up the lid.
  func point(_ x: Double, _ y: Double) -> SIMD3<Double> { let q = simd_quatd(angle: turn, axis: [0, 1, 0]); if flat { return base + q.act([x, y, 0]) }; let up = 0.105 + y; return base + q.act([x, 0.012 + up * cos(0.3), -0.1075 - up * sin(0.3)]) } }
func camera(_ eye: SIMD3<Double>, _ aim: SIMD3<Double>, portrait: Bool) -> simd_double4x4 { let z = simd_normalize(eye - aim), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x); return portrait ? simd_double4x4(SIMD4(-y, 0), SIMD4(x, 0), SIMD4(z, 0), SIMD4(eye, 1)) : simd_double4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(eye, 1)) }
func picture(_ macs: [Mac], _ cam: simd_double4x4, blur: Double) -> CVPixelBuffer { let inv = cam.inverse, frame = CGRect(x: 0, y: 0, width: W, height: H); var im = CIImage(color: CIColor(red: 0.4, green: 0.36, blue: 0.33)).cropped(to: frame)
  for m in macs { func px(_ x: Double, _ y: Double) -> CGPoint? { let p = inv * SIMD4(m.point(x, y), 1); return p.z < -0.1 ? CGPoint(x: 960 + F * p.x / -p.z, y: 720 + F * p.y / -p.z) : nil }
    guard let a = px(-m.w / 2, m.h / 2), let b = px(m.w / 2, m.h / 2), let c = px(m.w / 2, -m.h / 2), let d = px(-m.w / 2, -m.h / 2) else { continue }
    let f = CIFilter.perspectiveTransform(); f.inputImage = m.image; f.topLeft = a; f.topRight = b; f.bottomRight = c; f.bottomLeft = d; im = f.outputImage!.composited(over: im) }
  var b: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b); ctx.render(im.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: frame), to: b!); return b! }
func f4(_ m: simd_double4x4) -> simd_float4x4 { simd_float4x4(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)) }
@MainActor func run() async {
  let img = { (p: String) in CIImage(contentsOf: URL(fileURLWithPath: p))! }
  let macs = [Mac(id: .a, base: [-0.9, 0.72, -1.2], turn: 0.5, image: img("this-mac.png"), w: 0.3012, h: 0.1956), Mac(id: .b, base: [1.0, 0.45, -1.0], turn: -0.6, image: img("air-b.png"), w: 0.292, h: 0.19)]
  // A 55" TV on the leader Mac and a phone leaning on a shelf: their codes don't say how large they are.
  let tv = Mac(id: SpeakerID(rawValue: "C"), base: [0.1, 1.1, -2.4], turn: 0.1, image: img("tv-mac.png"), w: 1.21, h: 0.681, flat: true), phone = Mac(id: SpeakerID(rawValue: "D"), base: [-1.6, 1.2, 0.9], turn: 1.2, image: img("pages/phone.png"), w: 0.0651, h: 0.1411, flat: true)
  let t = RoomTracker(), c = LeaderConnection(); t.onMessage = { c.send($0) }; c.onConnected = { t.leaderSync().forEach(c.send) }
  func wait(_ s: Double = 6, _ test: () -> Bool) async -> Bool { let end = Date.now + s; while Date.now < end { if test() { return true }; try? await Task.sleep(for: .milliseconds(50)) }; return false }
  func mirror() { if c.isConnected, let on = c.state?.mapMode { t.mapMode = on } }
  c.connect(to: .init(name: "L", host: "127.0.0.1", httpPort: 18270)); _ = await wait { c.state != nil }; check("connected, map mode off", c.state?.mapMode == false, c.state?.speakers.map(\.id.rawValue) ?? [])
  _ = await wait { c.speakers.count == 4 }; t.kinds = Dictionary(uniqueKeysWithValues: c.speakers.map { ($0.id, $0.kind) }); check("a TV and a phone are speakers too", c.speakers.map(\.kind) == [.mac, .mac, .tv, .phone], c.speakers.map { "\($0.id.rawValue):\($0.kind.rawValue)" }); t.scanNewRoom(); var clock = 1.0
  func look(_ eye: SIMD3<Double>, _ aim: SIMD3<Double>, _ list: [Mac]? = nil, portrait: Bool = true, tracking: RoomTracker.Tracking = .normal) async { clock += 0.11; let cam = camera(eye, aim, portrait: portrait); t.update(transform: f4(cam), tracking: tracking, mapping: .extending, timestamp: clock); t.readMarkers(in: picture(list ?? macs, cam, blur: 0.9), intrinsics: K, camera: f4(cam), timestamp: clock); try? await Task.sleep(for: .milliseconds(90)) }
  func off(_ m: Mac) -> Double { t.anchors[m.id].map { simd_distance(SIMD3<Double>($0), m.base) } ?? 99 }
  func turned(_ m: Mac) -> Double { guard let a = t.speakerAnchors[m.id] else { return 99 }; let z = a.transform.columns.2; return abs(atan2(Double(z.x), Double(z.z)) - m.turn) * 180 / .pi }
  await look([0, 1.4, 1], [-0.9, 0.8, -1.2]); check("switch off: nothing placed", t.anchors.isEmpty)
  t.setMapMode(true); check("leader turns it on", await wait { c.state?.mapMode == true }); mirror()
  await look([-0.3, 1.4, 0.6], [-0.9, 0.8, -1.2], tracking: .limited("moving too fast")); check("waits for good tracking", t.anchors.isEmpty)
  await look([-0.4, 1.4, 0.5], [-0.9, 0.8, -1.2]); let began = Date.now; _ = await wait(5) { t.found == 1 }; print("     first picture took", Int(Date.now.timeIntervalSince(began) * 1000 + 90), "ms"); check("placed at first sight", t.found == 1 && off(macs[0]) < 0.4, String(format: "%.0f cm off", off(macs[0]) * 100))
  for i in 0...14 { let x = -1.3 + 0.1 * Double(i); await look([x, 1.35, 0.4], [-0.85, 0.8, -1.2], portrait: i != 7) }; for i in 0...14 { let x = 0.1 + 0.1 * Double(i); await look([x, 1.4, 0.5], [0.95, 0.6, -1]) }
  _ = await wait(1) { false }; for m in macs { check("Mac \(m.id.rawValue) after walking past", off(m) < 0.05, String(format: "%.1f cm off, turned %.0f° off", off(m) * 100, turned(m))) }; check("both found once, in the scan step", t.found == 2 && t.phase == .scanning && t.canListen)
  await look([0, 1.4, 0.6], tv.base, [tv]); await look([0.03, 1.4, 0.6], tv.base, [tv]); _ = await wait(0.6) { false }; check("a TV waits for a second viewpoint", t.anchors[tv.id] == nil && t.found == 2)
  for i in 1...8 { await look([0.1 * Double(i), 1.4, 0.6], tv.base, [tv]) }; _ = await wait(1) { false }; check("TV placed after a few steps", t.found == 3 && off(tv) < 0.05, String(format: "%.1f cm off, turned %.0f° off", off(tv) * 100, turned(tv)))
  for i in 0...8 { await look([-1.05, 1.35, 0.75 + 0.07 * Double(i)], phone.base, [phone]) }; _ = await wait(1) { false }; check("another phone placed up close", t.found == 4 && off(phone) < 0.05, String(format: "%.1f cm off, turned %.0f° off", off(phone) * 100, turned(phone)))
  _ = await wait { c.state?.room.anchored == true }; let r = c.state?.room.speakers ?? [:]; let d = hypot((r[.a]?.x ?? 0) - (r[.b]?.x ?? 0), (r[.a]?.z ?? 0) - (r[.b]?.z ?? 0)); check("leader has the same distance between them", abs(d - hypot(1.9, 0.2)) < 0.05, String(format: "%.2f m", d))
  check("everything found without a tap", c.speakers.allSatisfy { t.anchors[$0.id] != nil })
  t.placeSpeakers(); let spot = SIMD3<Float>(1.3, 0.45, -1); t.placeSpeaker(.b, at: spot); for i in 0...3 { await look([0.5 + 0.2 * Double(i), 1.3, 0.3], [1, 0.6, -1]) }; check("a tap wins over the camera", t.anchors[.b] == spot)
  var moved = macs[0]; moved.base = [-0.3, 0.72, -1.4]; for i in 0...7 { await look([-0.8 + 0.15 * Double(i), 1.3, 0.2], [-0.3, 0.8, -1.4], [moved]) }; check("a moved Mac is followed", off(moved) < 0.05, String(format: "%.1f cm off", off(moved) * 100))
  c.task?.cancel(with: .goingAway, reason: nil); check("connection lost", await wait { !c.isConnected }); check("map mode comes back with it", await wait(8) { c.isConnected && c.state?.mapMode == true } ); try? await Task.sleep(for: .seconds(1)); mirror(); check("and stays", c.state?.mapMode == true && t.mapMode && t.anchors[.b] == spot)
  t.setMapMode(true); for i in 0...7 { await look([0.3 + 0.15 * Double(i), 1.3, 0.3], [1, 0.6, -1]) }; check("switching it on again looks for all Macs", off(macs[1]) < 0.05, String(format: "%.1f cm off", off(macs[1]) * 100))
  t.startListening(); check("listening ends it", await wait { c.state?.mapMode == false }); mirror(); let a = t.anchors; await look([0.5, 1.3, 0.3], [1, 0.6, -1]); check("and stops moving speakers", t.anchors == a && !t.mapMode && t.leaderSync().count == 6)
  print(bad == 0 ? "all good" : "\(bad) FAILED"); exit(0) }
Task { @MainActor in await run() }
RunLoop.main.run()
