import Foundation

/// 持久化用户偏好。所有设置走 UserDefaults,Key 加 `MacExitLock.` 前缀避免冲突。
final class Settings {
    private let defaults = UserDefaults.standard

    private enum Key {
        static let enabled = "MacExitLock.enabled"
        static let holdDuration = "MacExitLock.holdDuration" // 秒
        static let excludedApps = "MacExitLock.excludedApps" // [BundleID]
    }

    /// 总开关。默认开启 —— 这是工具存在的意义。
    var enabled: Bool {
        get { (defaults.object(forKey: Key.enabled) as? Bool) ?? true }
        set { defaults.set(newValue, forKey: Key.enabled) }
    }

    /// 长按多久才算"确认退出"。范围 0.1 ~ 1.0 秒,默认 0.5。
    var holdDuration: Double {
        get {
            let v = (defaults.object(forKey: Key.holdDuration) as? Double) ?? 0.5
            return min(1.0, max(0.1, v))
        }
        set { defaults.set(min(1.0, max(0.1, newValue)), forKey: Key.holdDuration) }
    }

    /// 不启用 Cmd+Q 防误触的 App(按 Bundle ID)。
    /// 典型场景:会接管键盘输入的软件(如虚拟机 / 远程桌面类)。当前台 App 在列表内时,
    /// 本工具会完全停止事件监听(而非仅放行),以免主动型 tap 干扰其键盘虚拟化,导致如 Q 键失灵。
    var excludedApps: [String] {
        get {
            (defaults.array(forKey: Key.excludedApps) as? [String]) ?? Settings.defaultExcludedApps
        }
        set { defaults.set(newValue, forKey: Key.excludedApps) }
    }

    /// 默认排除一个会接管键盘的虚拟机:其键盘虚拟化与本工具的主动型 tap 不兼容。
    static let defaultExcludedApps = ["com.vmware.fusion"]

    func isExcluded(bundleID: String?) -> Bool {
        guard let bid = bundleID else { return false }
        return excludedApps.contains(bid)
    }

    static let allowedDurations: [Double] = stride(from: 0.1, through: 1.0, by: 0.05).map { $0 }
}