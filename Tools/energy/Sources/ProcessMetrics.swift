import CoreGraphics
import Darwin
import Foundation

func monotonicSeconds() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1e9
}

struct ProcessSample: Encodable {
    let at: Double
    let userCPU_ticks: UInt64
    let systemCPU_ticks: UInt64
    let energy_nj: UInt64
    let gpuTime_ns: UInt64?
    let performanceCoreEnergy_nj: UInt64
    let physicalFootprint_bytes: UInt64
    let lifetimePeakFootprint_bytes: UInt64
    let diskRead_bytes: UInt64
    let interruptWakeups: UInt64
    let thermalState: Int
    let screenAwake: Bool
    let lowPowerMode: Bool

    static func read() throws -> Self {
        var usage = rusage_info_v6()
        guard readOwnUsage(&usage) == 0 else { throw BenchError("读取自身进程资源失败") }
        var gpuTime: UInt64 = 0
        let gpuAvailable = readOwnGPUTime(&gpuTime) == 0
        return Self(at: monotonicSeconds(),
                    userCPU_ticks: usage.ri_user_time, systemCPU_ticks: usage.ri_system_time,
                    energy_nj: usage.ri_energy_nj, gpuTime_ns: gpuAvailable ? gpuTime : nil,
                    performanceCoreEnergy_nj: usage.ri_penergy_nj,
                    physicalFootprint_bytes: usage.ri_phys_footprint,
                    lifetimePeakFootprint_bytes: usage.ri_lifetime_max_phys_footprint,
                    diskRead_bytes: usage.ri_diskio_bytesread,
                    interruptWakeups: usage.ri_interrupt_wkups,
                    thermalState: ProcessInfo.processInfo.thermalState.rawValue,
                    screenAwake: CGDisplayIsAsleep(CGMainDisplayID()) == 0,
                    lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

struct CPUTimebase: Encodable {
    let numer: UInt32
    let denom: UInt32

    static func read() throws -> Self {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else {
            throw BenchError("读取 CPU 计数的 Mach 时间基失败")
        }
        return .init(numer: timebase.numer, denom: timebase.denom)
    }
}
