import CoreAudio
import Foundation

/// 可持久化的输入设备标识。Core Audio 的对象号只在本次设备连接期间有效。
public struct MicrophoneInputDevice: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let isSystemDefault: Bool
}

enum MicrophoneDevices {
    struct Device {
        let objectID: AudioObjectID
        let input: MicrophoneInputDevice
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let listSelector = kAudioHardwarePropertyDevices
    static let defaultSelector = kAudioHardwarePropertyDefaultInputDevice

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func list() -> [Device] {
        var property = address(listSelector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        let status = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return [] }

        var defaultProperty = address(defaultSelector)
        var currentDefault = AudioObjectID(kAudioObjectUnknown)
        var idSize = UInt32(MemoryLayout<AudioObjectID>.size)
        _ = AudioObjectGetPropertyData(system, &defaultProperty, 0, nil, &idSize, &currentDefault)

        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride).compactMap { objectID in
            var streams = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(objectID, &streams, 0, nil, &streamSize) == noErr,
                  streamSize > 0, let id = string(kAudioDevicePropertyDeviceUID, of: objectID),
                  let name = string(kAudioObjectPropertyName, of: objectID) else { return nil }
            return Device(objectID: objectID,
                          input: MicrophoneInputDevice(id: id, name: name, isSystemDefault: objectID == currentDefault))
        }.sorted { $0.input.name.localizedStandardCompare($1.input.name) == .orderedAscending }
    }

    private static func string(_ selector: AudioObjectPropertySelector, of objectID: AudioObjectID) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(objectID, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }
}
