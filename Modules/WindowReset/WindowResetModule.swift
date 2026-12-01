import AppKit
import SwiftUI

/// 01 复位当前窗口模块。
final class WindowResetModule: ToolkitModule {
    let code = "01"
    let name = "复位当前窗口"
    let symbolName = "rectangle.center.inset.filled"
    let summary = "把当前窗口复位到预设尺寸与位置。"

    func menuItems() -> [NSMenuItem] {
        let item = NSMenuItem(title: "复位当前窗口", action: #selector(resetWindow), keyEquivalent: "r")
        item.target = self
        return [item]
    }

    func settingsView() -> AnyView? {
        AnyView(WindowResetSettings())
    }

    @objc private func resetWindow() {
        WindowManager.adjustCurrentWindow()
    }
}
