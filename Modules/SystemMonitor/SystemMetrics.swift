import Foundation
import IOKit

/// #08 系统监控的三项采集。
///
/// 全部是轻量系统调用（实测合计约 0.054ms/次）：CPU 读 mach 的 CPU tick 差值、
/// GPU 读 IOAccelerator 的 `PerformanceStatistics`、内存读 `host_statistics64`。
/// 不需要 root，也不需要辅助功能授权。
final class SystemMetrics {
    static let shared = SystemMetrics()

    struct Snapshot {
        /// CPU 总占用率 0...1（所有核的 user+system+nice / 全部 tick）。
        let cpu: Double
        /// GPU 设备利用率 0...1。
        let gpu: Double
        /// 内存占用率 B 口径：(active + wired + compressed) / total，与活动监视器「已用内存」接近。
        let memoryUsed: Double
        /// 内存占用率 C 口径：(total − free − inactive − speculative) / total，含可回收部分。
        let memoryTotal: Double
        /// 系统内存压力等级：1 正常 / 2 警告 / 4 严重。
        let memoryPressure: Int
    }

    private var lastCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var cached: Snapshot?
    private var cachedAt = Date.distantPast
    /// 三个图标在同一轮定时器里依次取数，这里合并成一次真实采集。
    private let cacheWindow: TimeInterval = 0.4

    private init() {}

    /// 取一次快照。0.4 秒内重复调用返回缓存，避免三个图标各采一次。
    func snapshot() -> Snapshot {
        if let cached, Date().timeIntervalSince(cachedAt) < cacheWindow { return cached }
        let memory = sampleMemory()
        let snapshot = Snapshot(cpu: sampleCPU(),
                                gpu: sampleGPU(),
                                memoryUsed: memory.used,
                                memoryTotal: memory.total,
                                memoryPressure: samplePressure())
        cached = snapshot
        cachedAt = Date()
        return snapshot
    }

    // MARK: - CPU

    private func sampleCPU() -> Double {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                         &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return 0 }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.size))
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        for index in 0..<Int(cpuCount) {
            let base = index * Int(CPU_STATE_MAX)
            user   += UInt64(info[base + Int(CPU_STATE_USER)])
            system += UInt64(info[base + Int(CPU_STATE_SYSTEM)])
            idle   += UInt64(info[base + Int(CPU_STATE_IDLE)])
            nice   += UInt64(info[base + Int(CPU_STATE_NICE)])
        }

        let previous = lastCPUTicks
        lastCPUTicks = (user, system, idle, nice)
        // 第一次调用没有对比基准，返回 0，一秒后就有真实值。
        guard let previous else { return 0 }

        let deltaUser   = user   &- previous.user
        let deltaSystem = system &- previous.system
        let deltaIdle   = idle   &- previous.idle
        let deltaNice   = nice   &- previous.nice
        let total = deltaUser + deltaSystem + deltaIdle + deltaNice
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(deltaUser + deltaSystem + deltaNice) / Double(total)))
    }

    // MARK: - GPU

    private func sampleGPU() -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }

        // 与腾讯柠檬 LemonStat 的 McGpuInfo 同口径：遍历全部 IOAccelerator 条目，
        // 取 `Device Utilization %`（老机型回退 `GPU Activity(%)`），除以 100。
        // Apple Silicon 通常是单条目；遍历是为了兼容多 GPU / 独显机型。
        var peak = 0.0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let property = IORegistryEntryCreateCFProperty(
                service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue()
            IOObjectRelease(service)

            if let stats = property as? [String: Any] {
                let raw = (stats["Device Utilization %"] as? NSNumber)
                    ?? (stats["GPU Activity(%)"] as? NSNumber)
                if let utilization = raw {
                    peak = max(peak, min(1, max(0, utilization.doubleValue / 100)))
                }
            }
            service = IOIteratorNext(iterator)
        }
        return peak
    }

    // MARK: - 内存

    private func sampleMemory() -> (used: Double, total: Double) {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size
                                           / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }

        var physical: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &physical, &length, nil, 0) == 0, physical > 0 else {
            return (0, 0)
        }

        let page = Double(sysconf(_SC_PAGESIZE))
        let active = Double(stats.active_count) * page
        let inactive = Double(stats.inactive_count) * page
        let wired = Double(stats.wire_count) * page
        let compressed = Double(stats.compressor_page_count) * page
        let free = Double(stats.free_count) * page
        let speculative = Double(stats.speculative_count) * page
        let physicalBytes = Double(physical)

        let used = (active + wired + compressed) / physicalBytes
        let total = (physicalBytes - free - inactive - speculative) / physicalBytes
        return (min(1, max(0, used)), min(1, max(0, total)))
    }

    private func samplePressure() -> Int {
        var level: Int32 = 1
        var length = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level",
                           &level, &length, nil, 0) == 0 else { return 1 }
        return Int(level)
    }
}
