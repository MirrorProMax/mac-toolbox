import AppKit
import SwiftUI

/// 02 自适应居中模块。唯一带独立菜单栏图标的模块，图标生命周期由本模块自行管理，
/// App 宿主无需知道它的存在。
final class AdaptiveCenterModule: ToolkitModule {
    let code = "02"
    let name = "自适应居中"
    let symbolName = "circle.grid.2x2"
    let summary = "激活或跨屏时自动居中，开启时额外显示一个独立菜单栏图标。"

    private var statusItem: AdaptiveCenterStatusItem?

    func menuItems() -> [NSMenuItem] {
        let item = NSMenuItem(title: adaptiveTitle, action: #selector(toggleAdaptive), keyEquivalent: "")
        item.target = self
        return [item]
    }

    func settingsView() -> AnyView? {
        AnyView(AdaptiveCenterSettings())
    }

    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(adaptiveChanged),
            name: .toolboxAdaptiveCenterDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(adaptiveChanged),
            name: UserDefaults.didChangeNotification, object: nil)
        refresh()
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        AdaptiveCenterManager.shared.setEnabled(false)
        statusItem?.remove()
        statusItem = nil
    }

    @objc private func adaptiveChanged() { refresh() }

    private func refresh() {
        let enabled = Preferences.adaptiveCenter
        AdaptiveCenterManager.shared.setEnabled(enabled)
        if enabled && statusItem == nil {
            statusItem = AdaptiveCenterStatusItem()
        } else if !enabled && statusItem != nil {
            statusItem?.remove()
            statusItem = nil
        }
    }

    private var adaptiveTitle: String {
        Preferences.adaptiveCenter
            ? "✓ 自适应居中：开启（点此关闭）"
            : "自适应居中：关闭（点此开启）"
    }

    @objc private func toggleAdaptive() {
        Preferences.setAdaptiveCenter(!Preferences.adaptiveCenter)
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }
}
