import AppKit
import SwiftUI

/// 02 自适应居中模块。能力：菜单开关 + 设置 + 生命周期（后台监听）。
/// 菜单栏上的独立「复位」按钮属于 #01，不在本模块内。
final class AdaptiveCenterModule: ToolkitModule {
    let code = "02"
    let name = "自适应居中"
    let symbolName = "circle.grid.2x2"
    let summary = "激活或跨屏时自动居中，居中时拉伸锁定中心。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let item = NSMenuItem(title: self.adaptiveTitle,
                              action: #selector(AdaptiveCenterModule.toggleAdaptive), keyEquivalent: "")
        item.target = self
        return [item]
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(AdaptiveCenterSettings()) }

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
