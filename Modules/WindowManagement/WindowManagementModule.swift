import AppKit
import SwiftUI

/// #01 窗口管理：合并原「自适应居中」(#01) 与「复位窗口」(#02)。
/// 能力：菜单 + 设置 + 生命周期 + 独立复位图标。
/// 子功能编号只在源码 / 文档里区分（#01-1 自适应居中、#01-2 复位窗口），UI 不显示子编号。
final class WindowManagementModule: ToolboxModule {
    let code = "01"
    let name = "窗口管理"
    let symbolName = "macwindow"
    let summary = "自适应居中与复位窗口：窗口的位置、尺寸、磁吸反馈与动画。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle, .statusItem]

    /// 每次打开菜单重建，读到最新开关状态。复位动作仍只由菜单栏独立图标承担。
    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let centerOn = Preferences.adaptiveCenter
        let resetOn = Preferences.windowReset
        return [
            .toggle(centerOn ? "自适应居中：已开启" : "自适应居中：已关闭",
                    isOn: centerOn, target: self, action: #selector(toggleAdaptive),
                    toolTip: "切换窗口或跨屏时自动居中"),
            .separator(),
            .toggle(resetOn ? "复位窗口：已开启" : "复位窗口：已关闭",
                    isOn: resetOn, target: self, action: #selector(toggleReset),
                    toolTip: "开关：控制菜单栏上『复位窗口』按钮的显示"),
        ]
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WindowManagementSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: {
            // 旧例外列表的 skipReset 迁移为三态记录的忽略态（仅一次），必须在任何
            // 门禁读取记录之前完成。
            Preferences.migrateSkipResetToAppModeRecords()
            AdaptiveCenterManager.shared.setEnabled(Preferences.adaptiveCenter)
            ReopenRealignment.shared.setEnabled(Preferences.reopenRealign)
        },
        stop: {
            AdaptiveCenterManager.shared.setEnabled(false)
            ReopenRealignment.shared.setEnabled(false)
        }
    )

    /// 独立复位按钮：显隐由 #01-2 开关控制，点击才执行复位。
    let statusItemSpec: StatusItemSpec? = StatusItemSpec(
        symbolName: "macwindow",
        toolTip: "点击复位当前窗口",
        enabledKey: Preferences.windowResetKey,
        enabledDefault: Preferences.windowResetDefault,
        changeNotification: .toolboxWindowResetDidChange,
        onClick: { WindowManager.adjustCurrentWindow() }
    )

    @objc private func toggleAdaptive() {
        let next = !Preferences.adaptiveCenter
        Preferences.setAdaptiveCenter(next)
        AdaptiveCenterManager.shared.setEnabled(next)
        // 用户主动开启时才请求授权（启动时静默等待，避免反复弹「设备控制和数据访问」）。
        if next { AdaptiveCenterManager.shared.requestPermission() }
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }

    @objc private func toggleReset() {
        Preferences.setWindowReset(!Preferences.windowReset)
    }
}

/// 子功能各自保留原设置面板，用标签页切换，避免两套 Form 叠在一起。
/// 选中页签持久化（重开恢复上次停留页，2026-12-07 用户要求）。
private struct WindowManagementSettings: View {
    @AppStorage("settingsTab.01") private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            AdaptiveCenterSettings()
                .tabItem { Label("1. 自适应居中", systemImage: "circle.grid.2x2") }.tag(0)
            WindowResetSettings()
                .tabItem { Label("2. 复位窗口", systemImage: "macwindow") }.tag(1)
        }
        .frame(minHeight: 460)
    }
}
