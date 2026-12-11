import AppKit
import SwiftUI

/// #07 系统监控：菜单栏用四个独立圆环图标显示 CPU、GPU 占用率、内存压力与芯片温度。
///
/// - #07-1 CPU 占用率
/// - #07-2 GPU 占用率（阈值比其他两项高：桌面合成本身就常年 40–50%）
/// - #07-3 内存压力（环长 = 占用率，颜色 = 系统压力等级）
/// - #07-4 芯片温度（彩色弧到最低温、白色尾段延伸到最高温，颜色按最高温）
///
/// 四个图标各是独立 helper App（各自 bundle ID），所以 macOS 视为四个独立菜单栏图标，
/// 可各自 ⌘ 拖动排序、各自被系统隐藏。本模块只保留 #07 的设置面板；图标由
/// `App/StatusHelperHost.swift` 拉起，helper 源码在 `Modules/SystemMonitor/Helper/`。
/// 圆环只在采样值变化时锁定目标、做 0.5 秒短动画（10fps × 5 帧），静止时零重绘；动画期间不再采样，呈现值由 `SystemMetrics.displaySnapshot()` 缓动，底层采样节奏不变。
final class SystemMonitorModule: ToolboxModule, StatusHelperProvider {
    let code = "07"
    let name = "系统监控"
    let symbolName = "gauge.medium"
    let summary = "菜单栏用四个圆环显示 CPU、GPU、内存压力与芯片温度，可分别开关、单独排序。"
    /// 供宿主按编号推导图标生成顺序时估算 helper 入栏耗时；改图标数要同步这里。
    let helperIndicatorCount = 4

    // 图标已拆到独立 helper App，本模块不再声明 statusItem 能力。
    let capabilities: ModuleCapabilities = [.settings]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(SystemMonitorSettings()) }

    // 保留：helper 图标被点击时，主 App 收到通知后会调用这里弹出 #07 设置面板。
    static func openSettings() {
        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest, object: "07")
    }
}
