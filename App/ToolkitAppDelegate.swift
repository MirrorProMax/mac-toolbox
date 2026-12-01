import AppKit
import SwiftUI

/// App 宿主：只负责注册模块、管理窗口，不认识任何具体功能。
/// 功能的行为（菜单、设置、图标、监听）全部由 ModuleRegistry 中的模块自己实现。
final class ToolkitAppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var statusItemManager: StatusItemManager?
    private var settingsWC: NSWindowController?
    private var aboutWC: NSWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Preferences.registerAdaptiveCenterDefault()
        Preferences.registerWindowAreaDefaults()
        Preferences.registerIgnoredAppsDefault()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 由构建脚本生成的注册表装入本次编译包含的模块。
        GeneratedModules.install(into: ModuleRegistry.shared)

        menuBarController = MenuBarController(appDelegate: self)
        IgnoredAppsStore.shared.reload()

        // 独立图标由宿主统一管理；模块只声明 StatusItemSpec。
        statusItemManager = StatusItemManager()
        statusItemManager?.start()

        // 只启动声明了生命周期能力的模块。
        for module in ModuleRegistry.shared.modules(with: .lifecycle) {
            module.lifecycleSpec?.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        for module in ModuleRegistry.shared.modules(with: .lifecycle) {
            module.lifecycleSpec?.stop()
        }
        statusItemManager?.stop()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: - 窗口

    @objc func showSettings() {
        IgnoredAppsStore.shared.reload()
        if settingsWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ToolkitSettingsView()))
            window.title = "Mac 工具箱设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 820, height: 620))
            window.center()
            settingsWC = NSWindowController(window: window)
        }
        settingsWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout() {
        if aboutWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ToolkitAboutView()))
            window.title = "关于 Mac 工具箱"
            window.styleMask = [.titled, .closable]
            window.center()
            aboutWC = NSWindowController(window: window)
        }
        aboutWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct ToolkitAboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver").font(.system(size: 48))
            Text("Mac 工具箱").font(.title.bold())
            Text("菜单栏单一入口，把选中的模块聚合成一套功能。")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text("已启用模块：" + ModuleRegistry.shared.modules.map(\.name).joined(separator: "、"))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
        .frame(width: 360, height: 220)
    }
}
