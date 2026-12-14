import Foundation

/// #07 四个菜单栏指标的共享定义。主 App 与四个独立 helper 都编译这个文件。
/// rawValue 同时是 helper 的 bundle ID 尾缀与偏好键映射，不能随意改。
enum IndicatorKind: String, CaseIterable {
    case cpu
    case gpu
    case ram
    case temp

    /// 圆环中间的窄体标签。
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return "RAM"
        case .temp: return "TMP"
        }
    }

    /// 独立 helper 的 bundle identifier。四个不同 bundle ID = macOS 视为四个独立 App 图标，
    /// 才能各自 ⌘ 拖动排序、各自被系统单独隐藏。
    var bundleID: String { "com.example.mactoolbox.status.\(rawValue)" }

    /// 共享 plist 里的开关键名——与 Preferences 里的 systemMonitor*Key 字面值一致，
    /// 这里重写一份是为了让 helper 不依赖主 App 的 Preferences（那个文件牵涉很多模块）。
    var preferenceKey: String {
        switch self {
        case .cpu: return "systemMonitorCPU"
        case .gpu: return "systemMonitorGPU"
        case .ram: return "systemMonitorRAM"
        case .temp: return "systemMonitorTemp"
        }
    }

    var toolTip: String {
        switch self {
        case .cpu: return "#07-1 CPU 占用率"
        case .gpu: return "#07-2 GPU 占用率"
        case .ram: return "#07-3 内存压力"
        case .temp: return "#07-4 芯片温度"
        }
    }

    /// 设置面板里对应的选项卡序号。
    var tabIndex: Int {
        switch self {
        case .cpu: return 0
        case .gpu: return 1
        case .ram: return 2
        case .temp: return 3
        }
    }
}

/// helper 与主 App 之间的跨进程约定。
enum StatusBridge {
    static let settingsKey = "settingsTab.07"

    /// GPU 显示值取最近几次采样的平均。采样由 5s 轮询驱动，3 次≈15 秒。
    static let gpuAverageKey = "systemMonitorGPUAverage"
    static let gpuAverageDefault = 3
    static let gpuAverageMin = 1
    static let gpuAverageMax = 10

    /// helper 图标被点击：发给主 App 请求打开 #07 设置面板，object = 指标的 tabIndex。
    static let openSettingsNotification = "com.example.mactoolbox.status.openSettings"

    /// 排行 popover 跨进程互斥：任意 helper 弹出前广播此通知，其他 helper 收到即关自己的 popover。
    /// 单点 .transient 不覆盖「点另一个进程的菜单栏图标」——AppKit 不认为那是「点外部」，
    /// 所以 A 开着时点 B，A 不会自动关。object = 发起方的 kind.rawValue，用于过滤自己。
    static let closeRankingNotification = "com.example.mactoolbox.status.closeRanking"

    /// 跨进程共享开关值用 plist 文件，不用 App Group：本机自签名（无 team ID）下
    /// App Group 容器不生效，UserDefaults(suiteName:) 会静默退回各自的标准域，四个
    /// helper 进程读不到主 App 写的值。固定路径的 plist 是所有进程都能读的真相源。
    private static var stateFile: String {
        NSHomeDirectory() + "/Library/Application Support/MacToolbox/status-visibility.plist"
    }

    /// 主 App 把四个开关值与 GPU 平均次数写入共享文件。
    /// 传 nil 时保留文件里已有的次数，首次运行落默认值。
    static func writeAll(_ values: [IndicatorKind: Bool], gpuAverage: Int? = nil) {
        var dict: [String: Any] = [:]
        for kind in IndicatorKind.allCases {
            dict[kind.preferenceKey] = values[kind] ?? true
        }
        let count = gpuAverage ?? gpuAverageCount()
        dict[gpuAverageKey] = min(max(count, gpuAverageMin), gpuAverageMax)
        let dir = (stateFile as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        (dict as NSDictionary).write(toFile: stateFile, atomically: true)
    }

    /// helper 读取 GPU 平均次数。文件缺失或值非法时用默认 3 次。
    static func gpuAverageCount() -> Int {
        guard let dict = NSDictionary(contentsOfFile: stateFile) as? [String: Any],
              let raw = dict[gpuAverageKey] as? NSNumber else { return gpuAverageDefault }
        return min(max(raw.intValue, gpuAverageMin), gpuAverageMax)
    }

    /// helper 读取某个开关值。文件不存在（首次运行）时默认显示。
    /// 逐项按 NSNumber.boolValue 读，不能把整个字典 cast 成 [String: Bool]：
    /// plist 里混有 systemMonitorGPUAverage（Int），一旦整体 cast 失败，
    /// 四个开关会被静默当成默认 true，导致关闭后再打开图标不恢复。
    static func isEnabled(_ kind: IndicatorKind) -> Bool {
        guard let dict = NSDictionary(contentsOfFile: stateFile),
              let raw = dict[kind.preferenceKey] as? NSNumber else { return true }
        return raw.boolValue
    }
}
