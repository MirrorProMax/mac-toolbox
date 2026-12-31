import AppKit
import SwiftUI

/// #07 系统监控：菜单栏用四个圆环图标显示 CPU、GPU 占用率、内存压力与芯片温度。
///
/// - #07-1 CPU 占用率
/// - #07-2 GPU 占用率（阈值比其他两项高：桌面合成本身就常年 40–50%）
/// - #07-3 内存压力（环长 = 占用率，颜色 = 系统压力等级）
/// - #07-4 芯片温度（双环：上层彩色平均温压力率，底层中性色最高温峰值）
///
/// 四个圆环收回主 App，通过 `statusItemSpecs` 声明动态图标，由宿主统一创建，
/// 因此系统把工具箱的全部图标视为一组，其它 App 的图标不会插进中间。
/// 显隐、左键排行、右键设置各自保留；不能再各自 ⌘ 拖动排序（只能整组移动）。
/// 圆环只在采样值变化时锁定目标、做 0.5 秒短动画（10fps × 5 帧），静止时零重绘。
final class SystemMonitorModule: ToolboxModule {
    let code = "07"
    let name = "系统监控"
    let symbolName = "gauge.medium"
    let summary = "菜单栏用四个圆环显示 CPU、GPU、内存压力与芯片温度，可分别开关。"

    let capabilities: ModuleCapabilities = [.settings, .statusItem, .lifecycle]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(SystemMonitorSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { StatusIconEngine.shared.start() },
        stop: { StatusIconEngine.shared.stop() }
    )

    lazy var statusItemSpecs: [StatusItemSpec] = IndicatorKind.allCases.map { kind in
        StatusItemSpec(
            symbolName: "gauge.medium",
            enabledKey: kind.preferenceKey,
            enabledDefault: true,
            // 图标引擎在采样值变化 / 动画帧时推送通知，宿主不再 0.1s 定时轮询。
            changeNotification: .systemMonitorIconsDidChange,
            imageProvider: { appearance in
                StatusIconEngine.shared.image(for: kind, appearance: appearance)
            },
            onAnchorClick: { button in
                StatusIconEngine.shared.toggleRanking(kind: kind, anchor: button)
            },
            onRightClick: {
                UserDefaults.standard.set(kind.tabIndex, forKey: StatusBridge.settingsKey)
                SystemMonitorModule.openSettings()
            },
            accessibilityLabel: kind.label
        )
    }

    static func openSettings() {
        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest, object: "07")
    }
}
