import AppKit
import SwiftUI

/// 01 复位窗口模块。能力：菜单开关 + 设置 + 独立复位按钮。
final class WindowResetModule: ToolkitModule {
    let code = "01"
    let name = "复位窗口"
    let symbolName = "macwindow"
    let summary = "把当前窗口复位到预设尺寸与位置。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .statusItem]

    /// 下拉菜单里的 #01 是「开关」，不是复位动作本身 ——
    /// 复位动作由菜单栏上那个独立按钮承担，两处不要重复。
    /// 每次打开菜单重建，读到的始终是最新状态。
    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let item = NSMenuItem(title: self.resetTitle,
                              action: #selector(WindowResetModule.toggleReset), keyEquivalent: "")
        item.state = Preferences.windowReset ? .on : .off
        item.toolTip = "开关：控制菜单栏上「复位窗口」按钮的显示"
        item.target = self
        return [item]
    }

    // 必须显式标注 Optional：协议要求 SettingsSpec?，若让 Swift 推断成 SettingsSpec，
    // 属性无法匹配协议要求，会静默采用协议扩展的默认 nil 实现。
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WindowResetSettings()) }

    /// 菜单栏上的独立复位按钮：由 #01 开关控制显示，点击直接复位当前窗口。
    let statusItemSpec: StatusItemSpec? = StatusItemSpec(
        symbolName: "macwindow",
        toolTip: "复位窗口 · 点击复位当前窗口",
        enabledKey: Preferences.windowResetKey,
        enabledDefault: Preferences.windowResetDefault,
        changeNotification: .toolboxWindowResetDidChange,
        onClick: { WindowManager.adjustCurrentWindow() }
    )

    private var resetTitle: String {
        Preferences.windowReset ? "复位窗口：已开启" : "复位窗口：已关闭"
    }

    @objc private func toggleReset() {
        Preferences.setWindowReset(!Preferences.windowReset)
    }
}
