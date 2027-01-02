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

    /// 该实例负责采集的指标。四个图标收回主 App 后共用 shared（focus = nil，采全部）。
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
        /// 全部测温点的温度（摄氏度），保持 IOHID 传感器顺序；读不到时为空。
        /// #07-4 温度压力率用：对全部点求平均。
        let temps: [Double]
        /// #07-4 温度压力率（E 方案，用户 2026-12-11 定）：N 个测温点之和 / (N×100)，
        /// 即平均温度 / 100。单点极高会被其余低温点稀释，反映整体热压力；
        /// N 动态取当前设备实际读到的测温点数量，不同机型自动适配。
        var tempPressure: Double {
            guard !temps.isEmpty else { return 0 }
            return temps.reduce(0, +) / Double(temps.count) / 100
        }
    }

    private var lastCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    /// GPU 保留最近 N 次原始读数求平均（N 由 #07-2 设置页决定，默认 3 次）。
    /// GPU 采样由引擎的 5s 轮询驱动，3 次就是最近约 15 秒；只影响显示值，不改采样节奏。
    private var gpuSamples: [Double] = []
    private var cached: Snapshot?
    private var cachedAt = Date.distantPast
    /// CPU / 内存的合并窗口，只做本实例内的去抖。
    private let cacheWindow: TimeInterval = 0.4
    /// GPU 去抖上限 1s；实际采样由引擎的 5s 轮询驱动（窗口不成为瓶颈）。
    private let gpuCacheWindow: TimeInterval = 1.0

    // MARK: - 呈现层：目标锁定 + 定时长缓动
    //
    // 一个采样周期只锁定一个目标值，动画期间绝不再调用 snapshot()。
    // 旧实现每帧重新采样，目标在动画途中漂移，视觉上表现为「抽搐」（2026-12-11 用户反馈）。
    private struct DisplayState {
        var cpu = 0.0
        var gpu = 0.0
        var memoryUsed = 0.0
        var memoryTotal = 0.0
        var tempMin = 0.0
        var tempMax = 0.0
        /// #07-4 叠加环的每个测温点呈现值，逐点与动画目标做插值。
        var temps: [Double] = []

        init(_ s: Snapshot) {
            cpu = s.cpu
            gpu = s.gpu
            memoryUsed = s.memoryUsed
            memoryTotal = s.memoryTotal
            tempMin = s.tempMin
            tempMax = s.tempMax
            temps = s.temps
        }
    }

    /// 固定 5 帧 × 0.1s = 0.5s 走完一次过渡，落在 5s 采样周期内。
    static let displayFrames = 5
    private var displayed: DisplayState?
    /// 本轮动画的起点（锁定瞬间的呈现值）与目标（锁定瞬间采到的实际值）。
    private var animationFrom: DisplayState?
    private var animationTo: Snapshot?
    private var animationFrame = 0

    private func snapshot(from state: DisplayState, pressure: Int) -> Snapshot {
        Snapshot(cpu: state.cpu, gpu: state.gpu,
                 memoryUsed: state.memoryUsed, memoryTotal: state.memoryTotal,
                 memoryPressure: pressure,
                 tempMin: state.tempMin, tempMax: state.tempMax, temps: state.temps)
    }

    // 温度单独在后台队列采集：全扫 40 节点约 42ms，不能占主线程。
    private let tempQueue = DispatchQueue(label: "toolbox.temp", qos: .utility)
    /// 复用 IOHID client 与 services 数组：温度节点集合在一台机器上固定，
    /// 每次重建 client + matching + copyServices 约 6ms（占全扫的 12%）。
    /// 只在首次或读数为空（句柄失效）时重建；仅在 tempQueue 串行访问。
    private var tempClient: UnsafeMutableRawPointer?
    private var tempServices: UnsafeMutableRawPointer?

    deinit { releaseTempHandles() }

    private func releaseTempHandles() {
        if let services = tempServices { cfRelease(services); tempServices = nil }
        if let client = tempClient { cfRelease(client); tempClient = nil }
    }
    private var tempMin = 0.0
    private var tempMax = 0.0
    /// 全部测温点温度（传感器顺序），#07-4 叠加环用；主线程只读这份缓存。
    private var temps: [Double] = []
    private var tempLoading = false
    private var lastTempRequest = Date.distantPast
    /// 温度采集节流上限 1s；实际由引擎的 5s 轮询驱动（不会更快）。
    private let tempInterval: TimeInterval = 1.0


    /// 取一次快照（由引擎的 5s 轮询驱动）。GPU 1s 去抖，CPU / 内存 0.4s 去抖；温度只读后台缓存（不阻塞）。
    func snapshot() -> Snapshot {
        if focus == nil || focus == .temp { requestTemperatureIfNeeded() }
        let now = Date()
        let window = (focus == .gpu) ? gpuCacheWindow : cacheWindow
        if let cached, now.timeIntervalSince(cachedAt) < window { return cached }
        // focus 只采自己那一项；主 App 共用 shared（focus = nil）时采全部四项。
        let memory: (used: Double, total: Double) = (focus == nil || focus == .ram)
            ? sampleMemory() : (used: 0, total: 0)
        let snapshot = Snapshot(cpu: (focus == nil || focus == .cpu) ? sampleCPU() : 0,
                                gpu: (focus == nil || focus == .gpu) ? sampleGPU() : 0,
                                memoryUsed: memory.used,
                                memoryTotal: memory.total,
                                memoryPressure: (focus == nil || focus == .ram) ? samplePressure() : 1,
                                tempMin: tempMin,
                                tempMax: tempMax,
                                temps: temps)
        cached = snapshot
        cachedAt = now
        return snapshot
    }

    /// 一个采样周期只采一次：把当前实际值锁定为本轮动画目标，返回动画起点的呈现值。
    /// 引擎必须从起点开始画，而不是先画目标再插值回去——那正是「抽搐」的来源。
    func beginDisplayAnimation() -> Snapshot {
        let target = snapshot()
        animationTo = target
        animationFrom = displayed ?? DisplayState(target)
        animationFrame = 0
        return displayed.map { snapshot(from: $0, pressure: target.memoryPressure) } ?? target
    }

    /// 过渡帧：朝锁定的目标做 smoothstep 缓动，全程不再采样，目标恒定。
    /// 第 `displayFrames` 帧精确等于目标并清除锁定；静止期间不调用，零重绘。
    /// 压力等级是离散值，不插值。
    func displaySnapshot() -> Snapshot {
        guard let to = animationTo, let from = animationFrom else { return snapshot() }
        animationFrame += 1
        let t = min(1.0, Double(animationFrame) / Double(Self.displayFrames))
        let eased = t * t * (3 - 2 * t)   // smoothstep：首尾速度为 0，中段平滑
        func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * eased }
        var shown = DisplayState(to)
        shown.cpu         = lerp(from.cpu, to.cpu)
        shown.gpu         = lerp(from.gpu, to.gpu)
        shown.memoryUsed  = lerp(from.memoryUsed, to.memoryUsed)
        shown.memoryTotal = lerp(from.memoryTotal, to.memoryTotal)
        shown.tempMin     = lerp(from.tempMin, to.tempMin)
        shown.tempMax     = lerp(from.tempMax, to.tempMax)
        // 温度数组逐点插值：传感器数量固定，长度偶有变化时多出的点直接用目标值。
        let count = min(from.temps.count, to.temps.count)
        shown.temps = (0..<count).map { lerp(from.temps[$0], to.temps[$0]) }
        if to.temps.count > count { shown.temps.append(contentsOf: to.temps[count...]) }
        displayed = shown
        let result = snapshot(from: shown, pressure: to.memoryPressure)
        if animationFrame >= Self.displayFrames {
            animationTo = nil
            animationFrom = nil
        }
        return result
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
            let values = self.sampleTemperature()
            self.temps = values
            self.tempMin = values.min() ?? 0
            self.tempMax = values.max() ?? 0
            self.tempLoading = false
        }
    }

    /// 全扫 IOHID 温度传感器，返回每个测温点的摄氏度（保持传感器顺序）。
    /// 约 42ms，只在后台队列调用；无效读数（≤0）剔除，避免叠加环出现 0 长度段。
    private func sampleTemperature() -> [Double] {
        if tempClient == nil {
            guard let client = iohidCreate(nil) else { return [] }
            let page: Int32 = 0xff00       // kHIDPage_AppleVendor
            let usage: Int32 = 0x05        // kHIDUsage_AppleVendor_TemperatureSensor
            let matching: CFDictionary = [
                "PrimaryUsagePage" as CFString: NSNumber(value: page),
                "PrimaryUsage" as CFString: NSNumber(value: usage),
            ] as CFDictionary
            iohidSetMatching(client, matching)
            guard let services = iohidCopyServices(client) else {
                cfRelease(client)
                return []
            }
            tempClient = client
            tempServices = services
        }
        guard let services = tempServices else { return [] }

        var values: [Double] = []
        for index in 0..<cfArrayCount(services) {
            guard let service = cfArrayValue(services, index) else { continue }
            guard let event = iohidCopyEvent(service, 15, 0, 0) else { continue }
            // kIOHIDEventTypeTemperature = 15；字段 base = type << 16。
            let value = iohidGetFloat(event, UInt32(15 << 16))
            cfRelease(event)
            if value > 0 { values.append(value) }
        }
        // 一个读数都没有 ⇒ 句柄可能已失效，下次重建（不影响本轮沿用上一轮缓存）。
        if values.isEmpty { releaseTempHandles() }
        return values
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
        // 保留最近 N 次读数求平均，平滑掉单帧尖峰；N 从 UserDefaults 读，设置页改完下轮采样生效。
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
