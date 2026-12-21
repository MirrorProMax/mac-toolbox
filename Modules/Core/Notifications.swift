import Foundation

extension Notification.Name {
    /// 自适应居中开关变化：模块内部刷新监听状态时发出。
    static let toolboxAdaptiveCenterDidChange = Notification.Name("ToolboxAdaptiveCenterDidChange")
    /// 辅助功能授权状态变化（用户去系统设置勾选 / 撤销后）：设置面板据此刷新权限行。
    static let toolboxAccessibilityDidChange = Notification.Name("ToolboxAccessibilityDidChange")
    /// 复位窗口开关变化：宿据此即时增删菜单栏独立复位按钮。
    static let toolboxWindowResetDidChange = Notification.Name("ToolboxWindowResetDidChange")
    /// 某 App 的窗口模式记录变化（复位切换 / 设置页增删改）：#01-2 的模式列表据此刷新。
    static let toolboxWindowModeDidChange = Notification.Name("ToolboxWindowModeDidChange")
    /// 亮度控制（#02-1）开关变化：媒体运行时据此即时启停亮度键接管。
    static let toolboxBrightnessDidChange = Notification.Name("ToolboxBrightnessDidChange")
    /// 音量控制（#02-2）开关变化：媒体运行时据此即时启停音量键。
    static let toolboxVolumeDidChange = Notification.Name("ToolboxVolumeDidChange")
    /// 推出键自定义（#06）开关变化：监听器据此即时启停推出键检测。
    static let toolboxEjectLockDidChange = Notification.Name("ToolboxEjectLockDidChange")

    /// 接入 Home Assistant（#02-3）配置变化（总开关 / broker / 目标显示器 / 阻止睡眠）：
    /// 桥据此即时重连或停止。
    static let toolboxHADisplayDidChange = Notification.Name("ToolboxHADisplayDidChange")
    /// NativeLevel 实际值落定（亮度平滑追上目标 / 音量瞬时写入完成）：HA 桥据此把本机
    /// 调光同步到家庭 App。只在落定时发一次，不在每 20ms 的追赶循环里发。
    /// 桥自己下发的写入会在 NativeLevel 侧标记抑制，落定不回传，避免无意义的环。
    static let toolboxNativeLevelDidChange = Notification.Name("ToolboxNativeLevelDidChange")
    /// 亮度已在最低档（0%）还按下降低键：进入独立「黑屏」档位。
    /// 由 LevelKeyEngine 在全新按下时发出（连发到 0 后按住不放不重复发），
    /// HADisplayBridge 据此息屏。让「0% 最低亮度档」和「黑屏档」成为相邻两档。
    static let toolboxBrightnessFloorDown = Notification.Name("ToolboxBrightnessFloorDown")
}

/// `.toolboxNativeLevelDidChange` 的 userInfo 键。放 Core 供各模块共用，避免 feature 互相引用。
enum NativeLevelNotification {
    static let channel = "channel"
    static let stableKey = "stableKey"
    static let percent = "percent"
}
