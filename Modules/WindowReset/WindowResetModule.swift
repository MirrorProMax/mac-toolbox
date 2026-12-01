import AppKit
import SwiftUI

/// 01 复位当前窗口模块。
final class WindowResetModule: ToolkitModule {
    let code = "01"
    let name = "复位当前窗口"
    let symbolName = "rectangle.center.inset.filled"
    let summary = "把当前窗口复位到预设尺寸与位置。"

    /// 菜单在每次打开时重建，因此这里读到的始终是最新开关状态：
    /// 开启时才显示「复位当前窗口」按钮；关闭时只留一个开启入口，避免找不到开关。
    func menuItems() -> [NSMenuItem] {
        guard Preferences.windowReset else {
            let off = NSMenuItem(title: "复位功能：已关闭（点此开启）",
                                 action: #selector(enableReset), keyEquivalent: "")
            off.target = self
            return [off]
        }
        let item = NSMenuItem(title: "复位当前窗口", action: #selector(resetWindow), keyEquivalent: "r")
        item.target = self
        return [item]
    }

    func settingsView() -> AnyView? {
        AnyView(WindowResetSettings())
    }

    @objc private func enableReset() {
        Preferences.setWindowReset(true)
    }

    @objc private func resetWindow() {
        WindowManager.adjustCurrentWindow()
    }
}
