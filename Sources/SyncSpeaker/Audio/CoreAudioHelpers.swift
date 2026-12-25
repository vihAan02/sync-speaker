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

    func set<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, to value: T) throws {
        var (address, value) = (Self.address(selector), value)
        try check(AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value), "set property \(selector)")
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

    /// Every output a speaker could be on, apart from virtual and combined devices.
    static func outputs() -> [(id: AudioDeviceID, device: OutputDevice)] {
        system.getArray(kAudioHardwarePropertyDevices).compactMap { id in
            guard id.channels(kAudioObjectPropertyScopeOutput) > 0, let kind = id.speakerKind,
                  let uid = try? id.getString(kAudioDevicePropertyDeviceUID) else { return nil }
            return (id, OutputDevice(uid: uid, name: (try? id.getString(kAudioObjectPropertyName)) ?? "Unknown", kind: kind))
        }
    }

    /// Every input that something can be plugged into. The Mac's own microphone and those of Bluetooth headsets and
    /// iPhones would only hear the speakers. Combined devices are left out because the one that `SystemAudioTap` listens
    /// through is among them.
    static func inputs() -> [(id: AudioDeviceID, input: UIState.SoundInput)] {
        let others = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                      kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless,
                      kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate]
        return system.getArray(kAudioHardwarePropertyDevices).compactMap { id in
            guard id.channels(kAudioObjectPropertyScopeInput) > 0, !id.isBuiltInMicrophone, !others.contains(id.transport),
                  let uid = try? id.getString(kAudioDevicePropertyDeviceUID) else { return nil }
            return (id, UIState.SoundInput(uid: uid, name: (try? id.getString(kAudioObjectPropertyName)) ?? "Unknown"))
        }
    }

    private var isBuiltInMicrophone: Bool {
        transport == kAudioDeviceTransportTypeBuiltIn
            && (try? get(kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeInput, initial: UInt32(0))) == 0x696d6963 // 'imic'
    }

    var transport: UInt32 { (try? get(kAudioDevicePropertyTransportType, initial: UInt32(0))) ?? 0 }

    /// Nil for virtual and combined devices, which aren't speakers themselves.
    private var speakerKind: SpeakerKind? {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: .mac
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .tv
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeUnknown: nil
        default: .speaker
        }
    }

    func channels(_ scope: AudioObjectPropertyScope) -> Int {
        withVariableProperty(kAudioDevicePropertyStreamConfiguration, scope) { data in
            UnsafeMutableAudioBufferListPointer(data.assumingMemoryBound(to: AudioBufferList.self))
                .reduce(0) { $0 + Int($1.mNumberChannels) }
        } ?? 0
    }

    /// Which speaker each output channel feeds, as set in Audio MIDI Setup. Empty if the device doesn't say.
    func preferredChannelLabels() -> [AudioChannelLabel] {
        withVariableProperty(kAudioDevicePropertyPreferredChannelLayout, kAudioObjectPropertyScopeOutput) { data in
            let layout = data.assumingMemoryBound(to: AudioChannelLayout.self)
            guard layout.pointee.mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelDescriptions else { return [] }
            let first = data.advanced(by: MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!)
                .assumingMemoryBound(to: AudioChannelDescription.self)
            return (0..<Int(layout.pointee.mNumberChannelDescriptions)).map { first[$0].mChannelLabel }
        } ?? []
    }

    /// Reads a property whose size depends on the device.
    private func withVariableProperty<T>(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                         _ body: (UnsafeMutableRawPointer) -> T) -> T? {
        var address = Self.address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        let data = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { data.deallocate() }
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, data) == noErr else { return nil }
        return body(data)
    }

    private func firstStream(scope: AudioObjectPropertyScope) -> AudioStreamID? {
        getArray(kAudioDevicePropertyStreams, scope: scope).first
    }

    private func getArray(_ selector: AudioObjectPropertySelector,
                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = Self.address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var items = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, &items) == noErr else { return [] }
        return items
    }
}
