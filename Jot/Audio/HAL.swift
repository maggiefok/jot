import CoreAudio
import Foundation

/// Small wrappers around Core Audio's C API (the "HAL", hardware abstraction layer).
struct HALError: LocalizedError {
    let action: String
    let status: OSStatus
    var errorDescription: String? { "\(action) failed (Core Audio error \(status))" }
}

func halCheck(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw HALError(action: action, status: status) }
}

enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads a fixed-size property. Only use with plain C value types.
    static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    static func defaultInput() -> AudioObjectID? { device(kAudioHardwarePropertyDefaultInputDevice) }
    static func defaultOutput() -> AudioObjectID? { device(kAudioHardwarePropertyDefaultOutputDevice) }

    private static func device(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        guard let id = read(system, selector, AudioObjectID(kAudioObjectUnknown)), id != kAudioObjectUnknown else { return nil }
        return id
    }

    static func sampleRate(_ device: AudioObjectID) -> Double? {
        guard let rate = read(device, kAudioDevicePropertyNominalSampleRate, Float64(0)), rate > 0 else { return nil }
        return rate
    }

    static func name(_ object: AudioObjectID) -> String {
        var addr = address(kAudioObjectPropertyName)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return "Unknown device" }
        return value.takeRetainedValue() as String
    }

    /// True if some other app currently has an audio output running.
    static func otherAppIsPlaying() -> Bool {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return false }
        let ownPID = getpid()
        return ids.contains { id in
            guard read(id, kAudioProcessPropertyPID, pid_t(-1)) != ownPID else { return false }
            return read(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
        }
    }

    static var nowSeconds: Double { seconds(AudioGetCurrentHostTime()) }
    static func seconds(_ hostTime: UInt64) -> Double { Double(AudioConvertHostTimeToNanos(hostTime)) / 1e9 }
}
