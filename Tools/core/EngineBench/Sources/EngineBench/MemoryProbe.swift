import Darwin
import Foundation

/// 进程内存：phys_footprint，与活动监视器的"内存"一栏同口径，包含 GPU 上的统一内存分配。
enum ProcessMemory {
    static func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// 进程启动以来 phys_footprint 的最大值（内核记账）。
    static func lifetimePeakBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? UInt64(info.ledger_phys_footprint_peak) : 0
    }
}

/// 后台每 5 毫秒采一次 phys_footprint，记录区间峰值。
final class MemorySampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: UInt64 = 0
    private var running = true
    private var thread: Thread?

    init() {
        let thread = Thread { [weak self] in
            while let self, self.isRunning {
                let value = ProcessMemory.footprintBytes()
                self.lock.withLock { self.peak = max(self.peak, value) }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        thread.qualityOfService = .utility
        thread.start()
        self.thread = thread
    }

    private var isRunning: Bool { lock.withLock { running } }

    /// 返回自上次重置以来的峰值，并从当前值重新开始计。
    func takePeak() -> UInt64 {
        let current = ProcessMemory.footprintBytes()
        return lock.withLock {
            let result = max(peak, current)
            peak = current
            return result
        }
    }

    func stop() { lock.withLock { running = false } }
}

func gib(_ bytes: UInt64) -> Double { Double(bytes) / 1_073_741_824 }
func gib(_ bytes: Int) -> Double { Double(bytes) / 1_073_741_824 }
