import AppKit
import SwiftUI

/// #08 网页文件服务模块。能力：菜单 + 设置 + 生命周期。
/// 面向 iPhone Safari：HTTPS + 账号密码 + URL 令牌，不依赖「文件」App 的协议支持。
final class WebFileModule: ToolboxModule {
    let code = "08"
    let name = "网页文件服务"
    let symbolName = "globe"
    let summary = "iPhone Safari 直接访问：HTTPS + 账号密码 + URL 令牌，可浏览、上传、下载、删除文件。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WebFileSettings()) }

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let toggle = NSMenuItem(title: "网页文件服务",
                                action: #selector(toggleService),
                                keyEquivalent: "")
        toggle.target = self
        toggle.state = WebFilePreferences.enabled ? .on : .off
        toggle.toolTip = "勾选状态即当前开关；修改设置里的开关也可控制。"
        let copy = NSMenuItem(title: "复制 Safari 访问地址",
                              action: #selector(copyURL),
                              keyEquivalent: "")
        copy.target = self
        return [toggle, copy]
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

    @objc private func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(WebFileServer.shared.serverURL, forType: .string)
    }
}
