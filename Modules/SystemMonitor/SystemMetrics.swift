import Foundation
import IOKit

// Apple Silicon 的温度没有公开 API，走 IOHID 温度传感器（AppleVendor / TemperatureSensor）。
// 这套符号在公开 SDK 里没有头文件，用 @_silgen_name 直接声明；用法与业界工具一致，只读、无需授权。
@_silgen_name("IOHIDEventSystemClientCreate")
private func iohidCreate(_ allocator: CFAllocator?) -> UnsafeMutableRawPointer?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func iohidSetMatching(_ client: UnsafeMutableRawPointer?, _ matching: CFDictionary) -> Void
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func iohidCopyServices(_ client: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
@_silgen_name("CFArrayGetCount")
private func cfArrayCount(_ array: UnsafeMutableRawPointer?) -> CFIndex
@_silgen_name("CFArrayGetValueAtIndex")
private func cfArrayValue(_ array: UnsafeMutableRawPointer?, _ index: CFIndex) -> UnsafeRawPointer?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func iohidCopyEvent(_ service: UnsafeRawPointer?, _ type: Int64,
                            _ options: UInt32, _ timestamp: Int64) -> UnsafeMutableRawPointer?
@_silgen_name("IOHIDEventGetFloatValue")
private func iohidGetFloat(_ event: UnsafeMutableRawPointer?, _ field: UInt32) -> Double
@_silgen_name("CFRelease")
private func cfRelease(_ object: UnsafeRawPointer?) -> Void

/// #07 系统监控的四项采集。
///
/// CPU 读 mach tick 差值、GPU 读 IOAccelerator `PerformanceStatistics`、内存读
/// `host_statistics64`——三项都是轻量系统调用（合计约 0.054ms/次）。
/// 温度走 IOHID 传感器，全扫 40 个节点约 42ms，放到后台队列采集、主线程只读缓存，
/// 避免阻塞菜单栏刷新。全部不需要 root，也不需要辅助功能授权。
final class SystemMetrics {
    static let shared = SystemMetrics()

    /// 该实例负责采集的指标。主 App 内四个图标共用 shared（采全部）；
    /// 四个独立 helper 各自只采自己那一项，避免每个进程都后台扫温度。
    let focus: IndicatorKind?
    init(focus: IndicatorKind? = nil) { self.focus = focus }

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
        /// 芯片最低温（摄氏度），全传感器中的最小值；读不到时为 0。
        let tempMin: Double
        /// 芯片最高温（摄氏度），全传感器中的最大值；读不到时为 0。
        let tempMax: Double
    }

    private var lastCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    /// GPU 保留最近 N 次原始读数求平均（N 由 #07-2 设置页决定，默认 3 次）。
    /// GPU 每秒采样一次，3 次就是最近 3 秒；只影响显示值，不改采样节奏。
    private var gpuSamples: [Double] = []
    private var cached: Snapshot?
    private var cachedAt = Date.distantPast
    /// CPU / 内存的合并窗口；helper 拆分后每个进程只采自己那一项，这里只做本实例内的去抖。
    private let cacheWindow: TimeInterval = 0.4
    /// GPU 单独每秒采样一次：3 次平均 = 最近 3 秒，凑够后滚动。
    private let gpuCacheWindow: TimeInterval = 1.0

    // MARK: - 呈现层平滑（插值动画）
    //
    // 底层节奏：GPU 每秒、温度每秒（后台）、CPU / 内存 0.4s 去抖。
    // 这里只让「呈现值」在变化后的短动画里逼近「实际值」，不新增采样；静止后不再逐帧调用。
    private struct DisplayState {
        var cpu = 0.0
        var gpu = 0.0
        var memoryUsed = 0.0
        var memoryTotal = 0.0
        var tempMin = 0.0
        var tempMax = 0.0
    }
    private var displayed: DisplayState?
    private var lastDisplayAt = Date.distantPast
    /// 指数平滑时间常数（秒）：约 3τ≈0.45s 收敛到 95%。只作用于呈现层，不改采样频率。
    private let displayTau: TimeInterval = 0.15

    // 温度单独在后台队列采集：全扫 40 节点约 42ms，不能占主线程。
    private let tempQueue = DispatchQueue(label: "toolbox.temp", qos: .utility)
    private var tempMin = 0.0
    private var tempMax = 0.0
    private var tempLoading = false
    private var lastTempRequest = Date.distantPast
    /// 温度采集间隔：与图标刷新同为 1s；上一轮读数在下一轮完成前持续呈现。
    private let tempInterval: TimeInterval = 1.0


    /// 取一次快照。GPU 每秒刷新，CPU / 内存 0.4s 去抖；温度只读后台缓存（不阻塞）。
    func snapshot() -> Snapshot {
        if focus == nil || focus == .temp { requestTemperatureIfNeeded() }
        let now = Date()
        let window = (focus == .gpu) ? gpuCacheWindow : cacheWindow
        if let cached, now.timeIntervalSince(cachedAt) < window { return cached }
        // focus 只采自己那一项：helper 拆分后每个进程只画一个圆环，不浪费别的指标。
        let memory: (used: Double, total: Double) = (focus == nil || focus == .ram)
            ? sampleMemory() : (used: 0, total: 0)
        let snapshot = Snapshot(cpu: (focus == nil || focus == .cpu) ? sampleCPU() : 0,
                                gpu: (focus == nil || focus == .gpu) ? sampleGPU() : 0,
                                memoryUsed: memory.used,
                                memoryTotal: memory.total,
                                memoryPressure: (focus == nil || focus == .ram) ? samplePressure() : 1,
                                tempMin: tempMin,
                                tempMax: tempMax)
        cached = snapshot
        cachedAt = now
        return snapshot
    }

    /// 呈现层快照：底层 `snapshot()` 照常采样，显示值按指数平滑逼近实际值。
    /// 由圆环在「数值变化触发的短动画」里以 10fps 调用（3 帧后由 `settleDisplay()` 对齐）；
    /// 静止时不调用，不产生位图重绘。压力等级是离散值，不插值。
    func displaySnapshot() -> Snapshot {
        let actual = snapshot()
        let now = Date()
        let dt = min(max(now.timeIntervalSince(lastDisplayAt), 0), 0.5)  // 限幅，防止休眠回来一次跳变过猛
        lastDisplayAt = now

        guard var shown = displayed else {
            displayed = DisplayState(cpu: actual.cpu, gpu: actual.gpu,
                                     memoryUsed: actual.memoryUsed, memoryTotal: actual.memoryTotal,
                                     tempMin: actual.tempMin, tempMax: actual.tempMax)
            return actual
        }
        let k = 1 - exp(-dt / displayTau)
        func approach(_ current: Double, _ target: Double) -> Double {
            current + (target - current) * k
        }
        shown.cpu         = approach(shown.cpu, actual.cpu)
        shown.gpu         = approach(shown.gpu, actual.gpu)
        shown.memoryUsed  = approach(shown.memoryUsed, actual.memoryUsed)
        shown.memoryTotal = approach(shown.memoryTotal, actual.memoryTotal)
        shown.tempMin     = approach(shown.tempMin, actual.tempMin)
        shown.tempMax     = approach(shown.tempMax, actual.tempMax)
        displayed = shown

        return Snapshot(cpu: shown.cpu, gpu: shown.gpu,
                        memoryUsed: shown.memoryUsed, memoryTotal: shown.memoryTotal,
                        memoryPressure: actual.memoryPressure,
                        tempMin: shown.tempMin, tempMax: shown.tempMax)
    }

    /// 短动画开始前把时钟归零：停摆期间累积的 dt 会让第一帧直接跳到目标值，失去过渡感。
    func beginDisplayAnimation() {
        lastDisplayAt = Date()
    }

    /// 短动画结束后把呈现值对齐到当前实际值。
    /// 0.3 秒 10fps 只能收敛约 86%，不对齐就会永远停在中间值（静止后不再重绘）。
    func settleDisplay() -> Snapshot {
        let actual = snapshot()
        displayed = DisplayState(cpu: actual.cpu, gpu: actual.gpu,
                                 memoryUsed: actual.memoryUsed, memoryTotal: actual.memoryTotal,
                                 tempMin: actual.tempMin, tempMax: actual.tempMax)
        lastDisplayAt = Date()
        return actual
    }

    // MARK: - 温度调度（后台采集，主线程只读缓存）

    /// 每秒最多发起一次后台温度采集；采集期间沿用上一轮读数。
    private func requestTemperatureIfNeeded() {
        let now = Date()
        guard !tempLoading, now.timeIntervalSince(lastTempRequest) >= tempInterval else { return }
        lastTempRequest = now
        tempLoading = true
        tempQueue.async { [weak self] in
            guard let self else { return }
            let (lo, hi) = self.sampleTemperature()
            self.tempMin = lo
            self.tempMax = hi
            self.tempLoading = false
        }
    }

    /// 全扫 IOHID 温度传感器取极值。约 42ms，只在后台队列调用。
    private func sampleTemperature() -> (min: Double, max: Double) {
        guard let client = iohidCreate(nil) else { return (0, 0) }
        defer { cfRelease(client) }
        let page: Int32 = 0xff00       // kHIDPage_AppleVendor
        let usage: Int32 = 0x05        // kHIDUsage_AppleVendor_TemperatureSensor
        let matching: CFDictionary = [
            "PrimaryUsagePage" as CFString: NSNumber(value: page),
            "PrimaryUsage" as CFString: NSNumber(value: usage),
        ] as CFDictionary
        iohidSetMatching(client, matching)
        guard let services = iohidCopyServices(client) else { return (0, 0) }
        defer { cfRelease(services) }

        var low = Double.infinity
        var high = 0.0
        for index in 0..<cfArrayCount(services) {
            guard let service = cfArrayValue(services, index) else { continue }
            guard let event = iohidCopyEvent(service, 15, 0, 0) else { continue }
            // kIOHIDEventTypeTemperature = 15；字段 base = type << 16。
            let value = iohidGetFloat(event, UInt32(15 << 16))
            cfRelease(event)
            if value > 0 { low = min(low, value); high = max(high, value) }
        }
        return low.isFinite ? (low, high) : (0, 0)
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
        // 保留最近 N 次读数求平均，平滑掉单帧尖峰；N 从共享 plist 读，设置页改完下轮采样生效。
        let window = StatusBridge.gpuAverageCount()
        gpuSamples.append(peak)
        if gpuSamples.count > window {
            gpuSamples.removeFirst(gpuSamples.count - window)
        }
        return gpuSamples.reduce(0, +) / Double(gpuSamples.count)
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
