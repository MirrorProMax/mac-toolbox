import Foundation

/// #07 状态图标左键排行榜的数据源。
/// 只被四个独立 helper 编译：每个 helper 只展示自己那一项，每秒采一次所有进程。
/// CPU / 内存取当前值；能耗影响按「自启动以来、最多 12 小时」滚动，输出 0–100 相对值。
final class ProcessRanking: ObservableObject {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let value: String
        let sort: Double
    }

    @Published private(set) var entries: [Entry] = []
    /// GPU 用：最近 30 次（30 秒）整机利用率。
    @Published private(set) var gpuHistory: [Double] = []
    @Published private(set) var gpuCurrent = 0.0

    let kind: IndicatorKind

    private let queue = DispatchQueue(label: "toolbox.ranking", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastWall = mach_absolute_time()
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
        source.schedule(deadline: .now() + 1, repeating: 1.0)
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

        let infoPointer = UnsafeMutablePointer<rusage_info_v6>.allocate(capacity: 1)
        infoPointer.initialize(repeating: rusage_info_v6(), count: 1)
        defer { infoPointer.deinitialize(count: 1); infoPointer.deallocate() }

        var current: [Int32: (ticks: UInt64, energy: UInt64)] = [:]
        var cpuByApp: [String: Double] = [:]
        var memoryByApp: [String: UInt64] = [:]
        var energyByApp: [String: UInt64] = [:]

        for index in 0..<Int(count) / MemoryLayout<Int32>.size {
            let pid = pids[index]
            guard pid > 0 else { continue }

            infoPointer.pointee = rusage_info_v6()
            var raw: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(infoPointer)
            guard proc_pid_rusage(pid, Int32(RUSAGE_INFO_V6), &raw) == 0 else { continue }
            let info = infoPointer.pointee

            let path = executablePath(of: pid)
            let infoKey = appInfo(for: path.isEmpty ? processName(of: pid) : path)
            displayNames[infoKey.key] = infoKey.name

            let ticks = info.ri_user_time &+ info.ri_system_time
            let energy = info.ri_energy_nj
            current[pid] = (ticks, energy)

            if elapsed > 0, let previous = lastProc[pid] {
                let deltaTicks = ticks >= previous.ticks ? ticks - previous.ticks : 0
                let deltaEnergy = energy >= previous.energy ? energy - previous.energy : 0
                cpuByApp[infoKey.key, default: 0] += Double(deltaTicks) / Double(elapsed)
                energyByApp[infoKey.key, default: 0] += deltaEnergy
            }
            memoryByApp[infoKey.key, default: 0] += info.ri_phys_footprint
        }
        lastProc = current

        addEnergyToBucket(energyByApp)
        publish(cpu: cpuByApp, memory: memoryByApp)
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

    // MARK: - 能耗影响（12 小时相对值）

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
