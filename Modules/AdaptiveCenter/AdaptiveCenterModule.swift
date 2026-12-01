import AppKit
import SwiftUI

/// 02 自适应居中模块 —— 复合模块示例：菜单 + 设置 + 独立图标 + 生命周期。
/// 独立图标由宿主的 StatusItemManager 按 statusItemSpec 创建，本模块不持有 NSStatusItem。
final class AdaptiveCenterModule: ToolkitModule {
    let code = "02"
    let name = "自适应居中"
    let symbolName = "circle.grid.2x2"
    let summary = "激活或跨屏时自动居中，开启时额外显示一个独立菜单栏图标。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .statusItem, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let item = NSMenuItem(title: self.adaptiveTitle,
                              action: #selector(AdaptiveCenterModule.toggleAdaptive), keyEquivalent: "")
        item.target = self
        return [item]
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(AdaptiveCenterSettings()) }

    let statusItemSpec: StatusItemSpec? = StatusItemSpec(
        symbolName: "circle.grid.2x2",
        toolTip: "自适应居中已开启 · 点击复位当前窗口",
        enabledKey: Preferences.adaptiveCenterKey,
        enabledDefault: Preferences.adaptiveCenterDefault,
        changeNotification: .toolboxAdaptiveCenterDidChange,
        onClick: { WindowManager.adjustCurrentWindow() }
    )

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { AdaptiveCenterManager.shared.setEnabled(Preferences.adaptiveCenter) },
        stop: { AdaptiveCenterManager.shared.setEnabled(false) }
    )

    private var adaptiveTitle: String {
        Preferences.adaptiveCenter
            ? "✓ 自适应居中：开启（点此关闭）"
            : "自适应居中：关闭（点此开启）"
    }

    @objc private func toggleAdaptive() {
        let next = !Preferences.adaptiveCenter
        Preferences.setAdaptiveCenter(next)
        AdaptiveCenterManager.shared.setEnabled(next)
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }
}
