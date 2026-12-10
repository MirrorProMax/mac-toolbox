import AppKit
import SwiftUI

/// #07 系统监控：菜单栏用四个独立圆环图标显示 CPU、GPU 占用率、内存压力与芯片温度。
///
/// - #07-1 CPU 占用率
/// - #07-2 GPU 占用率（阈值比其他两项高：桌面合成本身就常年 40–50%）
/// - #07-3 内存压力（环长 = 占用率，颜色 = 系统压力等级）
/// - #07-4 芯片温度（彩色弧到最低温、白色尾段延伸到最高温，颜色按最高温）
///
/// 四个图标各带独立开关，全部由宿主 `StatusItemManager` 按 `statusItemSpecs` 创建；
/// 圆环以 30fps 重绘，呈现值由 `SystemMetrics.displaySnapshot()` 向实际采样值缓动（插值动画），底层采样节奏不变。
final class SystemMonitorModule: ToolboxModule {
    let code = "07"
    let name = "系统监控"
    let symbolName = "gauge.medium"
    let summary = "菜单栏用四个圆环图标分别显示 CPU、GPU 占用率、内存压力与芯片温度，可单独开关。"
    let capabilities: ModuleCapabilities = [.settings, .statusItem]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(SystemMonitorSettings()) }

    /// 数组顺序 = 菜单栏从左到右顺序 = 子编号顺序，宿主倒序创建以保证显示顺序。
    lazy var statusItemSpecs: [StatusItemSpec] = [
        // #07-1 CPU 占用率
        StatusItemSpec(
            symbolName: "cpu",
            toolTip: "#07-1 CPU 占用率",
            enabledKey: Preferences.systemMonitorCPUKey,
            enabledDefault: Preferences.systemMonitorCPUDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.displaySnapshot()
                return RingIcon.make(
                    label: "CPU",
                    fraction: snapshot.cpu,
                    tail: 0,
                    color: RingIcon.color(for: snapshot.cpu, warn: 0.6, critical: 0.85),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            refreshInterval: 1.0 / 30,
            onClick: { SystemMonitorModule.openSettings() }
        ),
        // #07-2 GPU 占用率
        StatusItemSpec(
            symbolName: "cpu",
            toolTip: "#07-2 GPU 占用率",
            enabledKey: Preferences.systemMonitorGPUKey,
            enabledDefault: Preferences.systemMonitorGPUDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.displaySnapshot()
                return RingIcon.make(
                    label: "GPU",
                    fraction: snapshot.gpu,
                    tail: 0,
                    color: RingIcon.color(for: snapshot.gpu, warn: 0.7, critical: 0.9),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            refreshInterval: 1.0 / 30,
            onClick: { SystemMonitorModule.openSettings() }
        ),
        // #07-3 内存压力
        StatusItemSpec(
            symbolName: "memorychip",
            toolTip: "#07-3 内存压力",
            enabledKey: Preferences.systemMonitorRAMKey,
            enabledDefault: Preferences.systemMonitorRAMDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.displaySnapshot()
                return RingIcon.make(
                    label: "RAM",
                    fraction: snapshot.memoryUsed,
                    tail: max(0, snapshot.memoryTotal - snapshot.memoryUsed),
                    color: RingIcon.color(forPressure: snapshot.memoryPressure),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            refreshInterval: 1.0 / 30,
            onClick: { SystemMonitorModule.openSettings() }
        ),
        // #07-4 芯片温度
        StatusItemSpec(
            symbolName: "thermometer",
            toolTip: "#07-4 芯片温度（彩色＝最低温，白色尾段到最高温）",
            enabledKey: Preferences.systemMonitorTempKey,
            enabledDefault: Preferences.systemMonitorTempDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.displaySnapshot()
                // 量程 0...100°C。彩色主弧画到最低温，白色尾段从最低温延伸到最高温。
                let low = min(1, max(0, snapshot.tempMin / 100))
                let high = min(1, max(0, snapshot.tempMax / 100))
                return RingIcon.make(
                    label: "TMP",
                    fraction: low,
                    tail: max(0, high - low),
                    color: RingIcon.color(forTemperature: snapshot.tempMax),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            refreshInterval: 1.0 / 30,
            onClick: { SystemMonitorModule.openSettings() }
        ),
    ]

    /// 左右键都打开 #07 设置面板（宿主对带 `.settings` 的模块统一这样接）。
    private static func openSettings() {
        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest, object: "07")
    }
}
