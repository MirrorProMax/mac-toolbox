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
        let on = Preferences.adaptiveCenter
        return [.toggle(on ? "自适应居中：已开启" : "自适应居中：已关闭",
                        isOn: on, target: self, action: #selector(AdaptiveCenterModule.toggleAdaptive),
                        toolTip: "开关：控制激活 / 跨屏时自动居中")]
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(AdaptiveCenterSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { AdaptiveCenterManager.shared.setEnabled(Preferences.adaptiveCenter) },
        stop: { AdaptiveCenterManager.shared.setEnabled(false) }
    )

    @objc private func toggleAdaptive() {
        let next = !Preferences.adaptiveCenter
        Preferences.setAdaptiveCenter(next)
        AdaptiveCenterManager.shared.setEnabled(next)
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }
}
