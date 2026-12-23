import re,glob,sys
ENV='ProcessInfo.processInfo.environment'
STUB='''
import Foundation
func stubScript(_ source: String) throws -> String {
    let path = ProcessInfo.processInfo.environment["SS_LOG"]!
    if !source.contains("player state") { let h = FileHandle(forWritingAtPath: path)!; h.seekToEndOfFile(); h.write(Data((source + "\\n--\\n").utf8)); try? h.close() }
    if source.contains("player state") { return "playing\\n55\\nSong\\nArtist\\n\\n200,5\\n12.25" }
    if source.contains("user playlists") { return "Morning\\nFocus\\n" }
    if source.contains("search library") { return "ABC1\\tSong\\tArt\\tAlb\\nbroken\\nDEF\\t\\t\\t\\n" }
    if source.contains("Boom") { throw StubError() }
    return ""
}
struct StubError: Error, CustomStringConvertible { var description: String { "Music got an error" } }
'''
def sub(p, pairs):
    s=open(p).read()
    for a,b in pairs:
        n=len(re.findall(a,s)); assert n>=1,(p,a); s=re.sub(a,b,s)
    open(p,'w').write(s)
P=[(r'= "_syncspeaker\._tcp"', f'= {ENV}["SS_TYPE"]!'),(r'= 47810', f'= UInt16({ENV}["SS_PORT"]!)! + 1'),(r'= 47811', f'= UInt16({ENV}["SS_PORT"]!)! + 2'),(r'= 8080', f'= UInt16({ENV}["SS_PORT"]!)!')]
RUN=[(r'(func run\(_ source: String\) throws -> String \{\n)', r'\1        if true { return try stubScript(source) }\n')]
MIC=[(r'await AVCaptureDevice\.requestAccess\(for: \.audio\)','await Task.yield() == ()'),(r'amplitude: 0\.35','amplitude: 0')]
SYN='''let rate = 48_000.0; try await Task.sleep(for: .milliseconds(100)); let a = Chirp.samples(up: true, sampleRate: rate, amplitude: 0.3, delay: 0.31, COUNT: 48_000), b = Chirp.samples(up: false, sampleRate: rate, amplitude: 0.2, delay: 0.5605, COUNT: 48_000); let mixed = zip(a, b).map { $0 + $1 }
'''
sub('old/Sources/SyncProtocol/Constants.swift',P); sub('new/Sources/SyncSpeaker/Protocol/Constants.swift',P)
sub('old/Sources/MusicControl/MusicController.swift',RUN); open('old/Sources/MusicControl/Stub.swift','w').write(STUB)
sub('new/Sources/SyncSpeaker/App/MusicController.swift',RUN); open('new/Sources/SyncSpeaker/App/Stub.swift','w').write(STUB)
sub('old/Apps/Mac/Sources/NodeAudio.swift',MIC+[(r'let recording = try await audio\.mic\.record\([^\n]*\n[^\n]*\n\s*let fs = recording\.sampleRate\n', lambda m: SYN.replace('COUNT','totalCount')+'let recording = (samples: mixed, sampleRate: rate); let fs = rate\n')])
sub('new/Sources/SyncSpeaker/Audio/Calibration.swift',MIC+[(r'let \(recording, rate\) = try await MicRecorder\.record\([^\n]*\n[^\n]*\n', lambda m: SYN.replace('COUNT','count')+'let recording = mixed\n')])

NAME=[(r'Host\.current\(\)\.localizedName \?\? ProcessInfo\.processInfo\.hostName', f'{ENV}["SS_NAME"] ?? "Mac"')]
sub('old/Apps/Mac/Sources/SettingsStore.swift',NAME); sub('new/Sources/SyncSpeaker/App/SettingsStore.swift',NAME)
