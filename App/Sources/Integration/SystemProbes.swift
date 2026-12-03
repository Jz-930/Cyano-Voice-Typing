import AVFoundation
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

/// 系统默认输入设备。
// TODO(实现方): 输入设备列表、默认设备变化的监听随真实麦克风采集一起做（核心线）；这里只取一次名字给设置界面显示。
enum DefaultMicrophone {
    /// 只查名字，不打开设备，不会触发麦克风权限询问。可能稍慢，不要在主线程调用。
    nonisolated static func name() -> String? {
        AVCaptureDevice.default(for: .audio)?.localizedName
    }
}
