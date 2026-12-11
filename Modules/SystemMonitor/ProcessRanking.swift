import Foundation

/// #07 状态图标左键排行榜的数据源。
/// 只被四个独立 helper 编译：每个 helper 只展示自己那一项，每 5 秒采一次所有进程。
/// CPU / 内存取当前值；TMP 栏的「能耗影响」按「自启动以来、最多 12 小时」的内核能耗累计滚动，输出 0–100 相对值。
///
/// 数据源（2026-12-11 定稿）：
/// - CPU / 内存：`proc_pidinfo(PROC_PIDTASKINFO)`，取 `pti_total_user + pti_total_system`、`pti_resident_size`（常驻集）。
///   ⚠️ Apple Silicon 上 CPU 时间是 **Mach tick 不是纳秒**（timebase 125/3 ≈ 41.7），但占用率用
///   deltaTicks / elapsed 的比值（分子分母同为 tick）即可，timebase 自动抵消——不要乘 timebase 或除 1e9。
/// - 能耗：`proc_pid_rusage(RUSAGE_INFO_V6)` 的 `ri_energy_nj`（内核 per-process CPU 硬件 DPE counter 估算，纳焦），
///   与活动监视器 Energy Impact / 12 hr Power 同源。⚠️ **调用方式极易写错**：`rusage_info_t` 是 `void *`，
///   必须用 `withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self) { proc_pid_rusage(pid, flavor, $0) } }`
///   让内核写入 464 字节结构体本体；若写成 `var raw: UnsafeMutableRawPointer? = ...; proc_pid_rusage(pid, flavor, &raw)`，
///   内核会把 464 字节写进 8 字节栈变量 → 栈溢出 → `__stack_chk_fail` → SIGABRT → helper 被杀、图标消失
///   （2026-12-11 08:36 三份 StatusHelper 崩溃报告正是此因）。正确写法实测遍历全部 PID EXIT=0、499 个读到能耗。
final class ProcessRanking: ObservableObject {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let value: String
        let sort: Double
    }

    @Published private(set) var entries: [Entry] = []
    /// GPU 用：最近 30 次（5 秒/次 = 2.5 分钟）整机利用率。
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var gpuCurrent = 0.0

    let kind: IndicatorKind

    private let queue = DispatchQueue(label: "toolbox.ranking", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastWall = mach_absolute_time()
    /// pid → (上次 CPU 累计 Mach tick, 上次累计能耗纳焦)。两者都是累计值，本轮取差值。
    private var lastProc: [Int32: (ticks: UInt64, energy: UInt64)] = [:]
    private var pathCache: [String: (key: String, name: String)] = [:]
    private var displayNames: [String: String] = [:]

    /// 12 小时切成 72 个 10 分钟桶；只留内存，helper 重启即从零开始。
    private let bucketSeconds: TimeInterval = 600
    private static let bucketCount = 72
    private var buckets: [[String: UInt64]] = Array(repeating: [:], count: ProcessRanking.bucketCount)
    private var currentBucket = -1

    private let gpuMetrics = SystemMetrics(focus: .gpu)

    init(kind: IndicatorKind) { self.kind = kind }

    func start() {
        guard timer == nil else { return }
        sample()
        let source = DispatchSource.makeTimerSource(queue: queue)
        // 5 秒一次（用户 2026-12-11 定）：与图标轮询一致，降低排行采样的常驻开销。
        source.schedule(deadline: .now() + 5, repeating: 5.0)
        source.setEventHandler { [weak self] in self?.sample() }
        source.resume()
        timer = source
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func sample() {
        if kind == .gpu {
            let value = gpuMetrics.snapshot().gpu
            DispatchQueue.main.async {
                self.gpuCurrent = value
                self.gpuHistory.append(value)
                if self.gpuHistory.count > 30 { self.gpuHistory.removeFirst(self.gpuHistory.count - 30) }
            }
            return
        }

        let now = mach_absolute_time()
        let elapsed = now - lastWall
        lastWall = now

        var pids = [Int32](repeating: 0, count: 4096)
        let count = pids.withUnsafeMutableBytes { raw -> Int32 in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, raw.baseAddress, Int32(raw.count))
        }
        guard count > 0 else { return }

        var current: [Int32: (ticks: UInt64, energy: UInt64)] = [:]
        var cpuByApp: [String: Double] = [:]
        var memoryByApp: [String: UInt64] = [:]
        var energyByApp: [String: UInt64] = [:]

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        for index in 0..<Int(count) / MemoryLayout<Int32>.size {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var info = proc_taskinfo()
            let read = withUnsafeMutablePointer(to: &info) { ptr in
                proc_pidinfo(pid, Int32(PROC_PIDTASKINFO), 0, ptr, taskInfoSize)
            }
            guard read == taskInfoSize else { continue }

            let path = executablePath(of: pid)
            let infoKey = appInfo(for: path.isEmpty ? processName(of: pid) : path)
            displayNames[infoKey.key] = infoKey.name

            // CPU 时间：Apple Silicon 上是 Mach tick。占用率 = deltaTicks / elapsed，
            // 分子分母同为 Mach tick，timebase 自动抵消——不要再乘 timebase 或除 1e9，
            // 否则占用率会被缩小约 1e9 倍（2026-12-11 曾引入此 bug）。
            let cpuTicks = info.pti_total_user &+ info.pti_total_system
            // 能耗：内核 per-process CPU 硬件 DPE counter 估算（纳焦），与活动监视器同源。
            // ⚠️ 必须让内核写入 464 字节结构体本体（见文件头注释），否则栈溢出崩溃。
            let energy = Self.energyNanojoules(pid: pid) ?? 0
            current[pid] = (cpuTicks, energy)

            if elapsed > 0, let previous = lastProc[pid] {
                let deltaTicks = cpuTicks >= previous.ticks ? cpuTicks - previous.ticks : 0
                cpuByApp[infoKey.key, default: 0] += Double(deltaTicks) / Double(elapsed)
                let deltaEnergy = energy >= previous.energy ? energy - previous.energy : 0
                energyByApp[infoKey.key, default: 0] &+= deltaEnergy
            }
            memoryByApp[infoKey.key, default: 0] += info.pti_resident_size
        }
        lastProc = current

        addEnergyToBucket(energyByApp)
        publish(cpu: cpuByApp, memory: memoryByApp)
    }

    /// 读取进程累计 CPU 能耗（纳焦）。RUSAGE_INFO_V6 的 ri_energy_nj。
    /// 正确写法：withMemoryRebound 把结构体指针转成 void** 传给内核，让内核往 464 字节本体写入。
    private static func energyNanojoules(pid: Int32) -> UInt64? {
        var info = rusage_info_v6()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, Int32(RUSAGE_INFO_V6), $0)
            }
        }
        return rc == 0 ? info.ri_energy_nj : nil
    }

    // MARK: - 进程信息

    private func executablePath(of pid: Int32) -> String {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = path.withUnsafeMutableBytes { raw -> Int32 in
            proc_pidinfo(pid, PROC_PIDPATHINFO, 0, raw.baseAddress, Int32(raw.count))
        }
        guard length > 0 else { return "" }
        return String(cString: path)
    }

    /// 路径读不到时（权限或进程刚退出）退回进程名，至少不让 App 落到同一个空 key。
    private func processName(of pid: Int32) -> String {
        var name = [CChar](repeating: 0, count: 64)
        let length = name.withUnsafeMutableBytes { raw -> Int32 in
            proc_name(pid, raw.baseAddress, UInt32(raw.count))
        }
        return length > 0 ? String(cString: name) : "PID \(pid)"
    }

    private func appInfo(for path: String) -> (key: String, name: String) {
        if let cached = pathCache[path] { return cached }
        var bundleURL: URL?
        if let range = path.range(of: ".app/") {
            let end = path.index(range.lowerBound, offsetBy: 4)
            bundleURL = URL(fileURLWithPath: String(path[..<end]))
        }
        let bundle = bundleURL.flatMap { Bundle(url: $0) }
        let bundleID = bundle?.bundleIdentifier
        let fallback = (path as NSString).lastPathComponent
        let name = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String ?? fallback
        let result = (key: bundleID ?? name, name: name)
        pathCache[path] = result
        return result
    }

    // MARK: - 能耗影响（12 小时内核能耗相对值）

    /// 传进来的是 ri_energy_nj 的纳焦累计（本轮采样增量），累计进 10 分钟桶。
    private func addEnergyToBucket(_ deltas: [String: UInt64]) {
        let index = Int(Date().timeIntervalSince1970 / bucketSeconds) % Self.bucketCount
        if index != currentBucket {
            buckets[index].removeAll(keepingCapacity: true)
            currentBucket = index
        }
        for (key, value) in deltas {
            buckets[index][key, default: 0] += value
        }
    }

    private func energyTotals() -> [String: UInt64] {
        var totals: [String: UInt64] = [:]
        for bucket in buckets {
            for (key, value) in bucket {
                totals[key, default: 0] += value
            }
        }
        return totals
    }

    // MARK: - 发布排行

    private func publish(cpu: [String: Double], memory: [String: UInt64]) {
        let result: [Entry]
        switch kind {
        case .cpu:
            result = cpu.map { key, value in
                Entry(id: key, name: displayNames[key] ?? key,
                      value: String(format: "%.1f%%", value * 100), sort: value)
            }.sorted { $0.sort > $1.sort }
        case .ram:
            result = memory.map { key, bytes in
                Entry(id: key, name: displayNames[key] ?? key,
                      value: Self.byteText(bytes), sort: Double(bytes))
            }.sorted { $0.sort > $1.sort }
        case .temp:
            let totals = energyTotals()
            let peak = totals.values.max() ?? 0
            result = totals.map { key, energy in
                let impact = peak > 0 ? Int(round(Double(energy) / Double(peak) * 100)) : 0
                return Entry(id: key, name: displayNames[key] ?? key,
                             value: "\(impact)", sort: Double(energy))
            }.sorted { $0.sort > $1.sort }
        case .gpu:
            result = []
        }
        DispatchQueue.main.async {
            self.entries = Array(result.prefix(10))
        }
    }

    private static func byteText(_ bytes: UInt64) -> String {
        let value = Double(bytes)
        if value >= 1_073_741_824 { return String(format: "%.1f GB", value / 1_073_741_824) }
        if value >= 1_048_576 { return String(format: "%.0f MB", value / 1_048_576) }
        return "\(bytes) B"
    }
}
