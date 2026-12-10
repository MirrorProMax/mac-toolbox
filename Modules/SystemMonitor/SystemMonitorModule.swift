import AppKit
import SwiftUI

/// #08 系统监控：菜单栏用三个独立圆环图标显示 CPU、GPU 占用率与内存压力。
///
/// - #08-1 CPU 占用率
/// - #08-2 GPU 占用率（阈值比其他两项高：桌面合成本身就常年 40–50%）
/// - #08-3 内存压力（环长 = 占用率，颜色 = 系统压力等级）
///
/// 三个图标各带独立开关，全部由宿主 `StatusItemManager` 按 `statusItemSpecs` 创建；
/// 圆环每秒重绘一次，数据来自 `SystemMetrics`。
final class SystemMonitorModule: ToolboxModule {
    let code = "08"
    let name = "系统监控"
    let symbolName = "gauge.medium"
    let summary = "菜单栏用三个圆环图标分别显示 CPU、GPU 占用率与内存压力，可单独开关。"
    let capabilities: ModuleCapabilities = [.settings, .statusItem]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(SystemMonitorSettings()) }

    lazy var statusItemSpecs: [StatusItemSpec] = [
        StatusItemSpec(
            symbolName: "cpu",
            toolTip: "CPU 占用率",
            enabledKey: Preferences.systemMonitorCPUKey,
            enabledDefault: Preferences.systemMonitorCPUDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.snapshot()
                return RingIcon.make(
                    label: "CPU",
                    fraction: snapshot.cpu,
                    tail: 0,
                    color: RingIcon.color(for: snapshot.cpu, warn: 0.6, critical: 0.85),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            onClick: { SystemMonitorModule.openSettings() }
        ),
        StatusItemSpec(
            symbolName: "cpu",
            toolTip: "GPU 占用率",
            enabledKey: Preferences.systemMonitorGPUKey,
            enabledDefault: Preferences.systemMonitorGPUDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.snapshot()
                return RingIcon.make(
                    label: "GPU",
                    fraction: snapshot.gpu,
                    tail: 0,
                    color: RingIcon.color(for: snapshot.gpu, warn: 0.7, critical: 0.9),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            onClick: { SystemMonitorModule.openSettings() }
        ),
        StatusItemSpec(
            symbolName: "memorychip",
            toolTip: "内存压力",
            enabledKey: Preferences.systemMonitorRAMKey,
            enabledDefault: Preferences.systemMonitorRAMDefault,
            imageProvider: { appearance in
                let snapshot = SystemMetrics.shared.snapshot()
                return RingIcon.make(
                    label: "RAM",
                    fraction: snapshot.memoryUsed,
                    tail: max(0, snapshot.memoryTotal - snapshot.memoryUsed),
                    color: RingIcon.color(forPressure: snapshot.memoryPressure),
                    foreground: RingIcon.foreground(for: appearance)
                )
            },
            onClick: { SystemMonitorModule.openSettings() }
        ),
    ]

    /// 左右键都打开 #08 设置面板（宿主对带 `.settings` 的模块统一这样接）。
    private static func openSettings() {
        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest, object: "08")
    }
}
