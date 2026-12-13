import AppKit
import SwiftUI

/// #08 WebDAV 服务模块。能力：菜单 + 设置 + 生命周期。
final class WebDAVModule: ToolboxModule {
    let code = "08"
    let name = "WebDAV 服务"
    let symbolName = "externaldrive.connected.to.line.below"
    let summary = "本机 HTTPS WebDAV 服务；账号密码手动配置，自签证书可刷新、导出与隔空投送。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(WebDAVSettings()) }

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let toggle = NSMenuItem(title: "WebDAV 服务",
                                action: #selector(toggleService),
                                keyEquivalent: "")
        toggle.target = self
        toggle.state = WebDAVPreferences.enabled ? .on : .off
        toggle.toolTip = "勾选状态即当前开关；修改设置里的开关也可控制。"
        let copy = NSMenuItem(title: "复制连接地址",
                              action: #selector(copyURL),
                              keyEquivalent: "")
        copy.target = self
        return [toggle, copy]
    }

    lazy var lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: {
            if WebDAVPreferences.enabled { WebDAVServer.shared.start() }
        },
        stop: {
            WebDAVServer.shared.stop()
        }
    )

    @objc private func toggleService() {
        WebDAVPreferences.enabled = !WebDAVPreferences.enabled
        if WebDAVPreferences.enabled {
            WebDAVServer.shared.start()
        } else {
            WebDAVServer.shared.stop()
        }
    }

    @objc private func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(WebDAVServer.shared.serverURL, forType: .string)
    }
}
