import Foundation
struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s } }
var rng = RNG(s: 0xDEADBEEF)
func b(_ d: Double) -> String { String(d.bitPattern, radix: 16) }
func r(_ a: Double, _ z: Double) -> Double { .random(in: a...z, using: &rng) }
#if OLD
func V(_ x: Double, _ z: Double) -> Vec2 { Vec2(x, z) }
func planLine(_ p: RenderPlan) -> String { p.speakers.map { "\(b($0.delaySeconds)) \(b($0.gain)) \($0.channel.map { $0 == 0 ? "left" : "right" } ?? "mono")" }.joined(separator: " ") + " \(p.head.map { b($0.x) + b($0.z) } ?? "-") \(p.facing.map { b($0.x) + b($0.z) } ?? "-")" }
func chirp(_ up: Bool, _ fs: Double, _ a: Float, _ d: Double, _ n: Int?) -> [Float] { Chirp.samples(up: up, sampleRate: fs, amplitude: a, delay: d, totalCount: n) }
func detect(_ up: Bool, _ rec: [Float], _ fs: Double) -> String { MatchedFilter.detect(template: Chirp.samples(up: up, sampleRate: fs), in: rec, sampleRate: fs).map { "\(b($0.time)) \(b($0.snr))" } ?? "nil" }
func solve(_ a: Double, _ c: Double) -> String { let s = TwoWaySolver.solve(xA: a, xB: c, staggerSeconds: 0.25); return "\(b(s.distanceMeters)) \(b(s.bLateBySeconds))" }
func est(_ e: ClockEstimator) -> String { let s = e.stats; return [s.offsetNs / 1e6, s.jitterNs / 1e6, s.roundTripNs / 1e6, s.skewPpm].map(b).joined(separator: " ") + " \(s.goodSamples)" }
func mkChunker() -> StreamChunker { StreamChunker(framesPerChunk: 480, channels: 2) }
func feed(_ c: inout StreamChunker, _ i: Int64, _ x: [Float], _ f: (Int64, UnsafeBufferPointer<Float>) -> Void) { x.withUnsafeBufferPointer { c.append(frameIndex: i, interleaved: $0, emit: f) } }
func enc(_ x: [Float], _ e: UInt32, _ i: Int64, _ p: Int64, _ n: Double) -> Data { x.withUnsafeBufferPointer { AudioChunkCodec.encode(header: AudioChunkHeader(channels: 2, format: .int16, sampleRate: 48000, epoch: e, frameIndex: i, ptsNs: p, nsPerFrame: n), samples: $0) } }
func dec(_ d: Data) -> String { guard let h = try? AudioChunkCodec.decodeHeader(d) else { return "bad" }; var o = [Float](); guard (try? AudioChunkCodec.decodeSamples(d, header: h, into: &o)) != nil else { return "bad" }; return "\(h.sampleRate) \(h.epoch) \(h.frameIndex) \(h.ptsNs) \(b(h.nsPerFrame)) \(o.map { String($0.bitPattern, radix: 16) }.joined(separator: ","))" }
func clockBytes(_ p: ClockPacket) -> Data { Data(p.encoded()) }
func clockDec(_ d: Data) -> ClockPacket? { d.withUnsafeBytes { ClockPacket(bytes: $0) } }
func clockStats() -> ClockStats { ClockStats(offsetMs: 1.5, jitterMs: 2, rttMs: 3, skewPpm: 4, samples: 5) }
func pt(_ x: Double, _ z: Double) -> UIState.Point { .init(x: x, z: z) }
func node(_ s: SpeakerID, _ c: ClockStats, _ p: PlayoutStats) -> UIState.Node { .init(speaker: s, name: "n", role: .leader, connected: true, clock: c, playout: p, target: SpeakerRender(delaySeconds: 0.1, gain: 0.5, channel: .right)) }
#else
func V(_ x: Double, _ z: Double) -> Vec2 { Vec2(x: x, z: z) }
func planLine(_ p: RenderPlan) -> String { p.speakers.map { "\(b($0.delaySeconds)) \(b($0.gain)) \($0.channel)" }.joined(separator: " ") + " \(p.head.map { b($0.x) + b($0.z) } ?? "-") \(p.facing.map { b($0.x) + b($0.z) } ?? "-")" }
func chirp(_ up: Bool, _ fs: Double, _ a: Float, _ d: Double, _ n: Int?) -> [Float] { Chirp.samples(up: up, sampleRate: fs, amplitude: a, delay: d, count: n) }
func detect(_ up: Bool, _ rec: [Float], _ fs: Double) -> String { MatchedFilter.detect(up: up, in: rec, sampleRate: fs).map { "\(b($0.time)) \(b($0.snr))" } ?? "nil" }
func solve(_ a: Double, _ c: Double) -> String { let s = Calibration.solve(xA: a, xB: c); return "\(b(s.distanceMeters)) \(b(s.bLateBySeconds))" }
func est(_ e: ClockEstimator) -> String { let s = e.stats; return [s.offsetMs, s.jitterMs, s.rttMs, s.skewPpm].map(b).joined(separator: " ") + " \(s.samples)" }
func mkChunker() -> StreamChunker { StreamChunker() }
func feed(_ c: inout StreamChunker, _ i: Int64, _ x: [Float], _ f: (Int64, UnsafeBufferPointer<Float>) -> Void) { x.withUnsafeBufferPointer { c.append(frameIndex: i, stereo: $0, emit: f) } }
func enc(_ x: [Float], _ e: UInt32, _ i: Int64, _ p: Int64, _ n: Double) -> Data { x.withUnsafeBufferPointer { AudioChunkHeader(sampleRate: 48000, epoch: e, frameIndex: i, ptsNs: p, nsPerFrame: n).encode($0) } }
func dec(_ d: Data) -> String { guard let (h, o) = AudioChunkHeader.decode(d) else { return "bad" }; return "\(h.sampleRate) \(h.epoch) \(h.frameIndex) \(h.ptsNs) \(b(h.nsPerFrame)) \(o.map { String($0.bitPattern, radix: 16) }.joined(separator: ","))" }
func clockBytes(_ p: ClockPacket) -> Data { p.encoded() }
func clockDec(_ d: Data) -> ClockPacket? { ClockPacket.decode(d) }
func clockStats() -> ClockStats { ClockStats(offsetMs: 1.5, jitterMs: 2, rttMs: 3, skewPpm: 4, samples: 5) }
func pt(_ x: Double, _ z: Double) -> Vec2 { .init(x: x, z: z) }
func node(_ s: SpeakerID, _ c: ClockStats, _ p: PlayoutStats) -> UIState.Node { .init(speaker: s, name: "n", role: .leader, clock: c, playout: p, target: SpeakerRender(delaySeconds: 0.1, gain: 0.5, channel: .right)) }
#endif
// Planner: 200 random walks
for _ in 0..<200 {
  var pl = RenderPlanner(); let sp = [V(r(-3, 0), r(-1, 1)), V(r(0, 3), r(-1, 1))]; var x = r(-4, 4), z = r(-4, 4), t = 0.0, a = r(0, 6.28); let locked = Bool.random(using: &rng)
  for i in 0..<300 { x += r(-0.2, 0.2); z += r(-0.2, 0.2); a += r(-0.3, 0.3); t += r(-0.001, 0.06)
    if i % 97 == 0 { pl.resetSmoothing() }
    print("P", planLine(pl.plan(speakers: sp, phone: i % 41 == 0 ? nil : V(x, z), forward: i % 5 == 0 ? nil : V(cos(a), sin(a)), locked: locked, time: t))) } }
// Timestamper + chunker with gaps, restarts, odd block sizes
for k in 0..<20 { let fs = k % 2 == 0 ? 48000.0 : 44100; var ts = StreamTimestamper(sampleRate: fs), ch = mkChunker(); var host = Int64(r(1e9, 1e12)), acc: Float = 0
  for i in 0..<1500 { let n = Int.random(in: 1...1500, using: &rng); let idx = ts.place(hostNs: host + Int64(r(-3e5, 3e5)), frames: n); print("T", idx, ts.presentationNs(for: idx + 100), b(ts.nsPerFrame))
    let blk = (0..<n * 2).map { _ -> Float in acc += 0.001; return acc }
    feed(&ch, idx, blk) { s, p in print("C", s, p.count, p.reduce(0, +).bitPattern) }
    host += Int64(Double(n) * 1e9 / fs); if i % 311 == 310 { host += Int64(r(1e7, 9e7)) }; if i % 700 == 699 { host -= 900_000_000 } } }
// Clock estimator
for _ in 0..<20 { var e = ClockEstimator(); var t = Int64(r(1e9, 1e13)); let off = r(-1e9, 1e9), sk = 1 + r(-6e-4, 6e-4)
  for _ in 0..<2500 { let d1 = Int64(r(1e5, 9e6)), d2 = Int64(r(1e5, 9e6)), t2 = Int64(Double(t + d1) * sk + off); let ok = e.add(.init(t1: t, t2: t2, t3: t2 + 9000, t4: t + d1 + d2 + 9000)); if ok { print("E", est(e), e.map!.localRefNs, e.map!.clusterRefNs, b(e.map!.rate), e.map!.toLocal(e.map!.toCluster(t))) }; t += 100_000_000 } }
// Chirps and detection
for i in 0..<24 { let fs = [48000.0, 44100, 96000][i % 3], n = Int(fs * 1.0); let u = chirp(true, fs, Float(r(0.001, 0.5)), r(0, 0.94), n), d = chirp(false, fs, Float(r(0.001, 0.5)), r(0, 0.94), n), e = chirp(true, fs, 0.2, r(0, 0.94), n), amp = r(0, 0.05); let rec = (0..<n).map { u[$0] + d[$0] + e[$0] + Float(r(-amp, amp)) }; print("D", detect(true, rec, fs), detect(false, rec, fs)); print("S", chirp(i % 2 == 0, fs, 0.35, 0, nil).map { String($0.bitPattern) }.joined(separator: " ")) }
print("D", detect(true, [0, 0], 48000), detect(true, [Float](repeating: 0, count: 48000), 48000))
for _ in 0..<200 { print("W", solve(r(0.2, 0.3), r(0.2, 0.3))) }
// Wire bytes
for n in [0, 2, 480, 960] { let x = (0..<n).map { _ in Float(r(-1.3, 1.3)) }; let d = enc(x, 77, Int64(r(-1e9, 1e12)), Int64(r(-1e9, 1e15)), r(20000, 23000)); print("A", d.map { String($0, radix: 16) }.joined()); print("a", dec(d)); print("a", dec(d.dropLast(1)), dec(Data(d.prefix(39)))); var bad = d; bad[0] = 0; print("a", dec(bad)) }
let cp = ClockPacket(kind: .pong, seq: 99, t1: -1, t2: 2, t3: Int64.max); print("K", clockBytes(cp).map { String($0, radix: 16) }.joined(), clockDec(clockBytes(cp)) == cp, clockDec(Data([1, 2])) == nil)
// JSON shapes
let je = JSONEncoder(); je.outputFormatting = .sortedKeys
func j(_ v: some Encodable) { print("J", String(decoding: try! je.encode(v), as: UTF8.self)) }
j(ControlMessage.hello(NodeHello(nodeID: "i", name: "n", role: .follower)))
j(ControlMessage.status(NodeStatus(nodeID: "i", name: "n", role: .follower, clock: clockStats(), playout: PlayoutStats())))
for c in [SpeakerRender.Channel.left, .right, .mono] { j(ControlMessage.renderPlan(SpeakerRender(delaySeconds: 0.25, gain: 0.5, channel: c))) }
j(ControlMessage.settings(NodeSettings(masterVolume: 0.5, trimSeconds: 0.001)))
j(ControlMessage.calibrate(CalibrationCommand(id: UInt64.max, recordStartClusterNs: 1, recordSeconds: 1, chirpStartClusterNs: [.a: 1, .b: 2])))
j(ControlMessage.calibrationResult(CalibrationReport(id: 1, speaker: .b, arrivals: [.a: 0.5], error: "x"))); j(ControlMessage.calibrationResult(CalibrationReport(id: 1, speaker: .b, arrivals: [:])))
j(PhoneMessage.anchor(SpeakerAnchor(speaker: .a, position: [1, 2, 3]))); j(PhoneMessage.pose(ListenerPose(position: [1, 2, 3], forward: nil, tracking: .limited))); j(PhoneMessage.lock(true)); j(PhoneMessage.resetRoom); j(PhoneMessage.spatialMode(.sweetSpot))
j(UIReply.playlists(["a"])); j(UIReply.searchResults(query: "q", tracks: [LibraryTrack(id: "1", name: "2", artist: "3", album: "4")])); j(UIReply.error("e"))
let room = UIState.Room(speakers: [.a: pt(1, 2), .b: pt(3, 4)], listener: pt(5, 6), head: nil, forward: pt(7, 8), locked: true, tracking: "normal", poseAgeMs: 9, anchored: true)
j(UIState(leaderName: "l", nodes: [node(.a, clockStats(), PlayoutStats()), node(.b, ClockStats(), PlayoutStats())], room: room, spatialMode: .off, playoutLatencyMs: 300, masterVolume: 0.5, music: UIState.Music(running: true, state: "playing", name: "s", artist: nil, album: "a", duration: 1, position: 2, volume: 3), capture: UIState.Capture(active: true, sampleRate: 48000, levelDb: -3, dropped: 1, error: "e"), calibration: UIState.Calibration(status: "done", message: "m", baselineMeters: 1, residualMs: 2)))
j(UIState.Music()); j(UIState.Capture()); j(UIState.Calibration())
