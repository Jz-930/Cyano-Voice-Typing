import CoreAudio
import Darwin
import Foundation

/// 进程占用的内存。
enum ProcessMemory {
    /// 物理内存占用（`phys_footprint`，和"活动监视器"里的"内存"一栏同一个口径），字节。取不到返回 nil。
    static func footprint() -> Int64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : nil
    }
}

/// 观察设备及默认输入的变动。只订阅设备属性，不打开输入。
@MainActor
final class MicrophoneNotifications {
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let listener: AudioObjectPropertyListenerBlock
    private var addresses: [AudioObjectPropertyAddress] = []

    init(onChange: @escaping @MainActor () -> Void) {
        listener = { _, _ in MainActor.assumeIsolated { onChange() } }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            if AudioObjectAddPropertyListenerBlock(system, &address, .main, listener) == noErr {
                addresses.append(address)
            }
        }
    }

    isolated deinit {
        for var address in addresses {
            AudioObjectRemovePropertyListenerBlock(system, &address, .main, listener)
        }
    }
}
