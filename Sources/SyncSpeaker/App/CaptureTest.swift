import Foundation

/// Diagnostic: records the system tap to a WAV to check it hears AirPlay/Music.app audio and mutes the speakers.
func captureTest(seconds: Double, path: String) throws {
    let tap = SystemAudioTap()
    try tap.start()
    defer { tap.stop() }
    let (rate, channels) = (tap.sampleRate, tap.channels)
    print("Capturing \(seconds) s of \(channels) channels at \(rate) Hz → \(path). Play something (AirPlay to this Mac, or Music.app).")

    var samples: [Float] = []
    let buffer = UnsafeMutablePointer<Float>.allocate(capacity: SystemAudioTap.maxBlockFrames * channels)
    defer { buffer.deallocate() }
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let block = tap.pop(into: buffer) {
            samples.append(contentsOf: UnsafeBufferPointer(start: buffer, count: block.frames * channels))
        } else {
            usleep(2_000)
        }
    }
    try wav(samples, channels: channels, sampleRate: UInt32(rate)).write(to: URL(fileURLWithPath: path))
    let peak = samples.reduce(0) { max($0, abs($1)) }
    print(String(format: "Wrote %.1f s, peak %.1f dBFS, dropped blocks: %d", Double(samples.count / channels) / rate, decibels(peak), tap.droppedBlocks))
    if peak == 0 { print("Warning: silence captured. Check System Settings › Privacy & Security › System Audio Recording.") }
}

/// 16-bit PCM WAV file contents.
private func wav(_ samples: [Float], channels: Int, sampleRate: UInt32) -> Data {
    let byteCount = UInt32(samples.count * 2)
    var data = Data("RIFF".utf8)
    data.appendLE(36 + byteCount)
    data.append(Data("WAVEfmt ".utf8))
    data.appendLE(UInt32(16))
    data.appendLE(UInt16(1)) // PCM
    data.appendLE(UInt16(channels))
    data.appendLE(sampleRate)
    data.appendLE(sampleRate * UInt32(channels * 2))
    data.appendLE(UInt16(channels * 2))
    data.appendLE(UInt16(16))
    data.append(Data("data".utf8))
    data.appendLE(byteCount)
    data.appendInt16LE(samples)
    return data
}
