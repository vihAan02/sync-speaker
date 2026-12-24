import CoreAudio
import Foundation

struct AudioError: Error, CustomStringConvertible {
    let description: String

    init(_ message: String) {
        description = message
    }
}

func check(_ status: OSStatus, _ what: @autoclosure () -> String) throws {
    if status == noErr { return }
    let bytes = withUnsafeBytes(of: status.bigEndian) { Array($0) }
    let fourCC = bytes.allSatisfy { (32...126).contains($0) } ? " '\(String(decoding: bytes, as: UTF8.self))'" : ""
    throw AudioError("\(what()) failed: OSStatus \(status)\(fourCC)")
}

extension AudioObjectID {
    static let unknown = AudioObjectID(kAudioObjectUnknown)
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func defaultOutput() throws -> AudioDeviceID {
        try system.get(kAudioHardwarePropertyDefaultOutputDevice, initial: unknown)
    }

    static func defaultInput() throws -> AudioDeviceID {
        try system.get(kAudioHardwarePropertyDefaultInputDevice, initial: unknown)
    }

    /// The HAL process object for this process (exists once it has touched Core Audio).
    static func currentProcess() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var object = unknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != unknown ? object : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func get<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) throws -> T {
        var address = Self.address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "get property \(selector)")
        return value
    }

    func getString(_ selector: AudioObjectPropertySelector) throws -> String {
        var address = Self.address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(self, &address, 0, nil, &size, $0) },
                  "get string property \(selector)")
        // Core Audio returns CF objects retained for the caller.
        return value?.takeRetainedValue() as String? ?? ""
    }

    func nominalSampleRate() throws -> Double {
        try get(kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
    }

    /// Seconds from the IOProc output timestamp until sound leaves the device.
    func outputLatency() -> Double {
        let scope = kAudioObjectPropertyScopeOutput
        var frames = (try? get(kAudioDevicePropertyLatency, scope: scope, initial: UInt32(0))) ?? 0
        frames += (try? get(kAudioDevicePropertySafetyOffset, scope: scope, initial: UInt32(0))) ?? 0
        if let stream = firstStream(scope: scope) {
            frames += (try? stream.get(kAudioStreamPropertyLatency, initial: UInt32(0))) ?? 0
        }
        return Double(frames) / ((try? nominalSampleRate()) ?? 48_000)
    }

    private func firstStream(scope: AudioObjectPropertyScope) -> AudioStreamID? {
        var address = Self.address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &streams) == noErr else { return nil }
        return streams.first
    }
}

extension AudioTimeStamp {
    /// Host time in nanoseconds, if the timestamp carries one.
    var hostNs: Int64? {
        mFlags.contains(.hostTimeValid) ? Int64(AudioConvertHostTimeToNanos(mHostTime)) : nil
    }
}
