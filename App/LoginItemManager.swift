import Foundation
import ServiceManagement

/// App 级「开机自动启动」（登录项）。
/// 这是整个工具箱应用的设置，与任何功能模块无关，因此归 App 层所有。
/// 状态直接以系统的 SMAppService 为准，不在 UserDefaults 里另存一份。
struct LoginItemManager {
    static func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            NSLog("设置登录项失败：\(error.localizedDescription)")
        }
    }

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// 首次使用默认开启开机启动：只在本机从未记录过该默认值时执行一次，
    /// 之后状态完全以系统为准（用户手动关掉不会被改回）。
    static func applyFirstLaunchDefaultIfNeeded() {
        let key = "launchAtLoginDefaultApplied"
        guard UserDefaults.standard.object(forKey: key) == nil else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard SMAppService.mainApp.status != .enabled else { return }
        setLaunchAtLogin(true)
    }
}
