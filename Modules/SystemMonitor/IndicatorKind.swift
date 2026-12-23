import Foundation

/// #07 四个菜单栏指标的共享定义。
/// rawValue 同时是偏好键映射的一部分，不能随意改。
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

    /// 开关键（与 Preferences 里的 systemMonitor*Key 字面值一致，持久化契约不变）。
    var preferenceKey: String {
        switch self {
        case .cpu: return "systemMonitorCPU"
        case .gpu: return "systemMonitorGPU"
        case .ram: return "systemMonitorRAM"
        case .temp: return "systemMonitorTemp"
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

/// #07 的共享设置键。四个图标收回主 App 后直接读 UserDefaults，不再跨进程。
enum StatusBridge {
    static let settingsKey = "settingsTab.07"

    /// GPU 显示值取最近几次采样的平均。采样由 5s 轮询驱动，3 次≈15 秒。
    static let gpuAverageKey = "systemMonitorGPUAverage"
    static let gpuAverageDefault = 3
    static let gpuAverageMin = 1
    static let gpuAverageMax = 10

    static func gpuAverageCount() -> Int {
        guard let raw = UserDefaults.standard.object(forKey: gpuAverageKey) as? NSNumber
        else { return gpuAverageDefault }
        return min(max(raw.intValue, gpuAverageMin), gpuAverageMax)
    }
}
