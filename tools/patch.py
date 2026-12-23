import os,re,sys
ENV='ProcessInfo.processInfo.environment'
def sub(p, pairs, maybe=False):
    if not os.path.exists(p): return # not in this branch yet
    s=open(p).read()
    for a,b in pairs:
        n=len(re.findall(a,s)); assert n>=1 or maybe,(p,a); s=re.sub(a,b,s)
    open(p,'w').write(s)
R=sys.argv[1]+'/Sources/SyncSpeaker/'
sub(R+'Protocol/Constants.swift',[(r'= "_syncspeaker\._tcp"', f'= {ENV}["SS_TYPE"]!'),(r'= 47810', f'= UInt16({ENV}["SS_PORT"]!)! + 1'),(r'= 47811', f'= UInt16({ENV}["SS_PORT"]!)! + 2'),(r'= 8080', f'= UInt16({ENV}["SS_PORT"]!)!')])
# Neutral names, so that no real one ends up in a picture.
sub(R+'App/SettingsStore.swift',[(r'Host\.current\(\)\.localizedName \?\? ProcessInfo\.processInfo\.hostName', f'{ENV}["SS_NAME"] ?? "Mac"')])
sub(R+'App/LeaderNode.swift',[(r'\[HostNames\.localIPv4, HostNames\.localHostName\]\.compactMap \{ \$0 \}', '["192.168.1.20", "living-room.local"]')], maybe=True)
# Music: never touch the user's Music app.
sub(R+'App/MusicController.swift',[(r'(func run\(_ source: String\) throws -> String \{\n)', r'\1        if true { return "" }\n')])
# Record what each output renders, then play silence.
sub(R+'Audio/PlayoutEngine.swift',[(r'(        ss_playout_render\(playout, hostNs, scratch, Int32\(frames\), sampleRate\)\n)', r'\1        Dump.write(playout, hostNs, scratch, frames)\n        memset(scratch, 0, frames * 8)\n')])
open(R+'Audio/Dump.swift','w').write('''
import CoreAudio
import Foundation
/// Test build only: writes every rendered block to a file, tagged by engine.
enum Dump {
    nonisolated(unsafe) static var line = "TARGET none"
    nonisolated(unsafe) static var file = fopen(ProcessInfo.processInfo.environment["SS_DUMP"]!, "wb")!
    static let lock = NSLock()
    static func write(_ playout: OpaquePointer, _ hostNs: Int64, _ s: UnsafePointer<Float>, _ frames: Int) {
        lock.withLock {
            var head: (Int64, Int64, Int64) = (Int64(Int(bitPattern: playout)), hostNs, Int64(frames))
            fwrite(&head, 24, 1, file); fwrite(s, 8, frames, file); fflush(file)
        }
    }
    /// A pretend TV: a private aggregate around the built-in speakers, visible to this process only.
    static let tv: Void = {
        guard ProcessInfo.processInfo.environment["SS_TV"] != nil else { return }
        let uid = try! AudioObjectID.defaultOutput().getString(kAudioDevicePropertyDeviceUID)
        var id = AudioObjectID.unknown
        AudioHardwareCreateAggregateDevice([kAudioAggregateDeviceNameKey: "Test TV", kAudioAggregateDeviceUIDKey: "test-tv-\\(getpid())", kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceMainSubDeviceKey: uid, kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]]] as CFDictionary, &id)
    }()
}
''')
sub(R+'Audio/CoreAudioHelpers.swift',[(r'case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeUnknown: nil', 'case kAudioDeviceTransportTypeAggregate: (try? getString(kAudioObjectPropertyName)) == "Test TV" ? .tv : nil\n        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeUnknown: nil'),
 (r'(static func outputs\(\) -> \[\(id: AudioDeviceID, device: OutputDevice\)\] \{\n        )', r'\1_ = Dump.tv\n        return ')])
# A pretend room: the microphone "hears" what every process rendered, delayed by distance and by each speaker's hidden latency.
sub(R+'Audio/MicRecorder.swift',[(r'guard await AVCaptureDevice\.requestAccess\(for: \.audio\) else \{ throw AudioError\("microphone access denied"\) \}\n',''),(r'try await record\(startHostNs','try await Air.record(startHostNs')])
open(R+'Audio/Air.swift','w').write('''
import Foundation
enum Air {
    static func record(startHostNs: Int64, seconds: Double) async throws -> (samples: [Float], sampleRate: Double) {
        while HostClock.nowNs() < startHostNs + Int64((seconds + 0.4) * 1e9) { try await Task.sleep(for: .milliseconds(20)) }
        let env = ProcessInfo.processInfo.environment
        let room = try JSONDecoder().decode([String: [Double]].self, from: Data(env["SS_AIR"]!.utf8))
        let dump = URL(fileURLWithPath: env["SS_DUMP"]!), me = dump.lastPathComponent, prefix = me.split(separator: "-").prefix(2).joined(separator: "-") + "-"
        let mic = room[me.dropFirst(prefix.count) + ".0"]!
        var out = [Float](repeating: 0, count: Int(seconds * 48_000))
        for i in out.indices { out[i] = Float.random(in: -0.002...0.002) }
        for file in try FileManager.default.contentsOfDirectory(at: dump.deletingLastPathComponent(), includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix(prefix) {
            fflush(Dump.file)
            let data = try Data(contentsOf: file); var engines: [Int64] = []; var o = 0
            data.withUnsafeBytes { raw in
                while o + 24 <= raw.count {
                    let id = raw.loadUnaligned(fromByteOffset: o, as: Int64.self), host = raw.loadUnaligned(fromByteOffset: o + 8, as: Int64.self), n = Int(raw.loadUnaligned(fromByteOffset: o + 16, as: Int64.self)); o += 24
                    guard o + n * 8 <= raw.count else { break }
                    if !engines.contains(id) { engines.append(id) }
                    if let s = room[file.lastPathComponent.dropFirst(prefix.count) + ".\\(engines.firstIndex(of: id)!)"] {
                        let meters = ((s[0] - mic[0]) * (s[0] - mic[0]) + (s[1] - mic[1]) * (s[1] - mic[1])).squareRoot()
                        let at = (Double(host - startHostNs) / 1e9 + s[2] + meters / 343) * 48_000
                        if at > -20_000, at < Double(out.count) { for f in 0..<n { let i = Int(at.rounded()) + f; if i >= 0, i < out.count { out[i] += raw.loadUnaligned(fromByteOffset: o + f * 8, as: Float.self) / Float(1 + meters) } } }
                    }
                    o += n * 8
                }
            }
        }
        return (out, 48_000)
    }
}
''')
# Map mode: say which target would be shown.
sub(R+"App/MapScreen.swift",[(r"(    func show\(_ speaker: SpeakerID\?\) \{\n)", r"""\1        let line = "TARGET " + (speaker?.rawValue ?? "none")
        if line != Dump.line { print(line); Dump.line = line }
        if true { return }
""")], maybe=True)
sub(R+"App/MapScreens.swift",[(r"(    func show\(_ targets: Set<ScreenTarget>\) \{\n)", r"""\1        let line = "TARGET " + (targets.isEmpty ? "none" : targets.map { $0.speaker.rawValue + ($0.display.map { "@" + $0 } ?? "") }.sorted().joined(separator: ","))
        if line != Dump.line { print(line); Dump.line = line }
        if true { return }
""")])

# The test build can't capture what the Mac plays at all: that source is the tone here. Before the sound input branch, `--source tone` is what keeps it closed; opening the tap anyway stops the program.
sub(R+'Audio/SystemAudioTap.swift',[(r'(    func start\(\) throws \{\n)', r'\1        fatalError("the test build never opens the system audio tap")\n')])
sub(R+'App/LeaderSource.swift',[(r'case \.systemTap: SystemAudioTap\(\)','case .systemTap: ToneGenerator(channels: 2)')], maybe=True)
# A pretend sound input: exists while the file SS_INPUT does, which holds "rate channels". Everything after the device's callback is real.
sub(R+'Audio/CoreAudioHelpers.swift',[(r'(static func inputs\(\) -> \[\(id: AudioDeviceID, input: UIState\.SoundInput\)\] \{\n)', r'\1        if true { return Fake.format == nil ? [] : [(id: AudioObjectID.unknown, input: UIState.SoundInput(uid: "test-hdmi", name: "Test HDMI Capture"))] }\n')], maybe=True)
sub(R+'Audio/DeviceInput.swift',[(r'switch AVCaptureDevice\.authorizationStatus\(for: \.audio\) \{','switch AVAuthorizationStatus.authorized {'),
 (r'\(try\? device\.get\(kAudioDevicePropertyDeviceIsAlive, initial: UInt32\(0\)\)\) != 1 \|\| \(try\? device\.nominalSampleRate\(\)\) != sampleRate','Fake.format?.rate != sampleRate'),
 (r'sampleRate = try device\.nominalSampleRate\(\)','sampleRate = Fake.format!.rate'),
 (r'device\.channels\(kAudioObjectPropertyScopeInput\)','Fake.format!.channels'),
 (r'try\? device\.set\(kAudioDevicePropertyBufferFrameSize, to: UInt32\(256\)\)\n',''),
 (r'try check\(AudioDeviceCreateIOProcIDWithBlock\(&procID, device, nil\) \{ _, input, inputTime, _, _ in','fake = Fake { input, inputTime in'),
 (r'\}, "AudioDeviceCreateIOProcIDWithBlock\(input\)"\)','}'),
 (r'        try check\(AudioDeviceStart\(device, procID\), "AudioDeviceStart\(input\)"\)\n',''),
 (r'guard let procID else \{ return \}\n        AudioDeviceStop\(device, procID\)\n        AudioDeviceDestroyIOProcID\(device, procID\)\n        self\.procID = nil','fake?.cancel(); fake = nil'),
 (r'private var procID: AudioDeviceIOProcID\?','private var fake: Fake?')])
if os.path.exists(R+'Audio/DeviceInput.swift'): open(R+'Audio/Fake.swift','w').write('''
import CoreAudio
import Foundation
/// Test build only: a console on an HDMI capture card. Plays a 20 ms burst at every full half second of the host clock,
/// left and right in turn (on both if mono), and hands it over in blocks of 256 frames like a real device: once the last frame is in.
final class Fake: @unchecked Sendable {
    static var format: (rate: Double, channels: Int)? {
        guard let path = ProcessInfo.processInfo.environment["SS_INPUT"], let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let parts = text.split(separator: " ").compactMap { Double($0) }
        return parts.count == 2 ? (parts[0], Int(parts[1])) : nil
    }
    private let done = DispatchSemaphore(value: 0)
    private var on = true
    init(_ block: @escaping (UnsafePointer<AudioBufferList>, UnsafePointer<AudioTimeStamp>) -> Void) {
        let (rate, channels) = Self.format!; var info = mach_timebase_info(); mach_timebase_info(&info); let base = info
        let thread = Thread { [self] in
            Thread.becomeRealTime() // as Core Audio's threads are
            let data = UnsafeMutablePointer<Float>.allocate(capacity: 256 * channels)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(1024 * channels), mData: data))
            let start = HostClock.nowNs(); var n: Int64 = 0
            while on {
                let first = start + Int64(Double(n) / rate * 1e9), end = first + Int64(256 / rate * 1e9)
                while HostClock.nowNs() < end { usleep(300) }
                if Self.format == nil { usleep(1000); continue } // unplugged: no more blocks
                for f in 0..<256 {
                    let ns = first + Int64(Double(f) / rate * 1e9), phase = Double(ns % 500_000_000) / 1e9, side = Int(ns / 500_000_000) % 2
                    let v = phase < 0.02 ? Float(0.5 * sin(Double.pi * phase / 0.02) * sin(2 * Double.pi * 1000 * phase)) : 0
                    for c in 0..<channels { data[f * channels + c] = channels == 1 || c == side ? v : 0 }
                }
                var time = AudioTimeStamp(); time.mHostTime = UInt64(first) * UInt64(base.denom) / UInt64(base.numer); time.mFlags = .hostTimeValid
                block(&list, &time); n += 256
            }
            data.deallocate(); done.signal()
        }
        thread.qualityOfService = .userInteractive; thread.start()
    }
    func cancel() { on = false; done.wait() }
}
''')
