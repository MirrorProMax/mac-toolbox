import AppKit
import SwiftUI

/// #08 网页文件服务模块。能力：菜单 + 设置 + 生命周期。
/// 面向 iPhone Safari：HTTPS + 账号密码 + 多个共享文件夹，不依赖「文件」App 的协议支持。
final class WebFileModule: ToolboxModule {
    let code = "08"
    let name = "网页文件服务"
    let symbolName = "globe"
    let summary = "在浏览器里浏览、上传、下载 Mac 文件。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WebFileSettings()) }

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let toggle = NSMenuItem(title: "网页文件服务",
                                action: #selector(toggleService),
                                keyEquivalent: "")
        toggle.target = self
        toggle.state = WebFilePreferences.enabled ? .on : .off
        let copyBrowser = NSMenuItem(title: "复制浏览器地址",
                                     action: #selector(copyBrowserURL),
                                     keyEquivalent: "")
        copyBrowser.target = self
        let copyRaw = NSMenuItem(title: "复制文件地址",
                                 action: #selector(copyURL),
                                 keyEquivalent: "")
        copyRaw.target = self
        return [toggle, copyBrowser, copyRaw]
    }

    lazy var lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: {
            if WebFilePreferences.enabled { WebFileServer.shared.start() }
        },
        stop: {
            WebFileServer.shared.stop()
        }
    )

    @objc private func toggleService() {
        WebFilePreferences.enabled = !WebFilePreferences.enabled
        if WebFilePreferences.enabled {
            WebFileServer.shared.start()
        } else {
            WebFileServer.shared.stop()
        }
    }

    @objc private func copyBrowserURL() {
        copy(WebFileServer.shared.browserURL)
    }

    @objc private func copyURL() {
        copy(WebFileServer.shared.serverURL)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
