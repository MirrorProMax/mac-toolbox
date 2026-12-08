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
    /// 推出键锁屏（#06）开关变化：监听器据此即时启停推出键长按检测。
    static let toolboxEjectLockDidChange = Notification.Name("ToolboxEjectLockDidChange")

    /// 接入 Home Assistant（#02-3）配置变化（总开关 / broker / 目标显示器 / 阻止睡眠）：
    /// 桥据此即时重连或停止。
    static let toolboxHADisplayDidChange = Notification.Name("ToolboxHADisplayDidChange")
    /// NativeLevel 实际值落定（亮度平滑追上目标 / 音量瞬时写入完成）：HA 桥据此把本机
    /// 调光同步到家庭 App。只在落定时发一次，不在每 20ms 的追赶循环里发。
    static let toolboxNativeLevelDidChange = Notification.Name("ToolboxNativeLevelDidChange")
    /// 本机用户**开始**调光（按键 / 菜单改变目标的那一刻）。与落定通知是一对：
    /// 落定要等整段追赶收敛才发，外部追赶器在那之前可能已经把用户的操作覆盖掉。
    /// #02-3 家庭 App 桥收到后立刻取消该屏的亮度追赶，把控制权交还用户。
    static let toolboxNativeLevelWillChange = Notification.Name("ToolboxNativeLevelWillChange")
}

/// `.toolboxNativeLevelDidChange` 的 userInfo 键。放 Core 供各模块共用，避免 feature 互相引用。
enum NativeLevelNotification {
    static let channel = "channel"
    static let stableKey = "stableKey"
    static let percent = "percent"
}
