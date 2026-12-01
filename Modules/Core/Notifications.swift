import Foundation

extension Notification.Name {
    /// 自适应居中开关变化：模块内部刷新监听状态时发出。
    static let toolboxAdaptiveCenterDidChange = Notification.Name("ToolboxAdaptiveCenterDidChange")
    /// 复位窗口开关变化：宿据此即时增删菜单栏独立复位按钮。
    static let toolboxWindowResetDidChange = Notification.Name("ToolboxWindowResetDidChange")
}
