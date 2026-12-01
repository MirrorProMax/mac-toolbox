import AppKit
import SwiftUI

/// 01 复位当前窗口模块。能力：菜单 + 设置。
final class WindowResetModule: ToolkitModule {
    let code = "01"
    let name = "复位当前窗口"
    let symbolName = "rectangle.center.inset.filled"
    let summary = "把当前窗口复位到预设尺寸与位置。"
    let capabilities: ModuleCapabilities = [.menu, .settings]

    /// 菜单每次打开时重建，读到的始终是最新开关状态：
    /// 开启时才显示「复位当前窗口」按钮；关闭时只留一个开启入口。
    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        guard Preferences.windowReset else {
            let off = NSMenuItem(title: "复位功能：已关闭（点此开启）",
                                 action: #selector(WindowResetModule.enableReset), keyEquivalent: "")
            off.target = self
            return [off]
        }
        let item = NSMenuItem(title: "复位当前窗口",
                              action: #selector(WindowResetModule.resetWindow), keyEquivalent: "r")
        item.target = self
        return [item]
    }

    // 必须显式标注 Optional：协议要求 SettingsSpec?，若让 Swift 推断成 SettingsSpec，
    // 属性无法匹配协议要求，会静默采用协议扩展的默认 nil 实现。
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WindowResetSettings()) }

    @objc private func enableReset() {
        Preferences.setWindowReset(true)
    }

    @objc private func resetWindow() {
        WindowManager.adjustCurrentWindow()
    }
}
