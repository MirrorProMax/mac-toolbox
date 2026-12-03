import AppKit
import SwiftUI

/// App 宿主：只负责注册模块、管理窗口，不认识任何具体功能。
/// 功能的行为（菜单、设置、图标、监听）全部由 ModuleRegistry 中的模块自己实现。
final class ToolboxAppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var statusItemManager: StatusItemManager?
    private var settingsWC: NSWindowController?
    private var aboutWC: NSWindowController?
    private var quickSettingsWC: NSWindowController?
    private var quickSettingsCode: String?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Preferences.registerAdaptiveCenterDefault()
        Preferences.registerWindowAreaDefaults()
        Preferences.registerIgnoredAppsDefault()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 首次使用默认开启开机启动（只执行一次，之后以系统状态为准）。
        LoginItemManager.applyFirstLaunchDefaultIfNeeded()

        // 由构建脚本生成的注册表装入本次编译包含的模块。
        GeneratedModules.install(into: ModuleRegistry.shared)

        menuBarController = MenuBarController(appDelegate: self)
        IgnoredAppsStore.shared.reload()

        // 独立图标由宿主统一管理；模块只声明 StatusItemSpec。
        statusItemManager = StatusItemManager()
        statusItemManager?.start()

        // 独立图标右键 → 该模块的设置浮窗（如右键 #01-2 复位按钮直接看 #01-2 设置）。
        NotificationCenter.default.addObserver(
            self, selector: #selector(showQuickSettings(_:)),
            name: .toolboxQuickSettingsRequest, object: nil)

        // 常规窗口被红点关闭时回收 .accessory 策略。
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification, object: nil)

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

    /// Safari 扩展弹窗的「打开设置」按钮通过 `optionclicksaver://settings` 唤起容器 App
    /// （scheme 注册在 Info.plist 的 CFBundleURLTypes）。
    func application(_ application: NSApplication,
                     open urls: [URL]) {
        for url in urls where url.scheme == "optionclicksaver" {
            showSettings()
        }
    }

    // MARK: - 窗口

    /// 菜单栏 App 平时是 .accessory（无 Dock 图标），其窗口不进台前调度、
    /// 会被压在所有普通窗口后面（像拖动文件时的浮动小窗）。
    /// 有常规窗口可见时临时切 .regular（窗口获得独立窗口位、可 Cmd-Tab），
    /// 窗口全关后切回 .accessory。
    private var showingRegularWindows = false
    private func updateActivationPolicy() {
        let hasVisibleWindow = [settingsWC?.window, aboutWC?.window, quickSettingsWC?.window]
            .contains(where: { $0?.isVisible == true })
        guard hasVisibleWindow != showingRegularWindows else { return }
        showingRegularWindows = hasVisibleWindow
        NSApp.setActivationPolicy(hasVisibleWindow ? .regular : .accessory)
    }

    @objc private func windowWillClose(_ note: Notification) {
        guard let win = note.object as? NSWindow,
              [settingsWC?.window, aboutWC?.window, quickSettingsWC?.window]
                  .contains(where: { $0 === win }) else { return }
        updateActivationPolicy()
    }

    @objc func showSettings() {
        IgnoredAppsStore.shared.reload()
        if settingsWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ToolboxSettingsView()))
            window.title = "Mac 工具箱设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 820, height: 620))
            window.center()
            settingsWC = NSWindowController(window: window)
        }
        settingsWC?.showWindow(nil)
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 菜单栏图标左键：设置窗口已显示就关掉，否则打开。
    @objc func toggleSettings() {
        if let window = settingsWC?.window, window.isVisible {
            window.orderOut(nil)
            updateActivationPolicy()
            return
        }
        showSettings()
    }

    /// 右键独立菜单栏图标：弹出该模块自己的设置浮窗，位于点击处下方。
    @objc private func showQuickSettings(_ note: Notification) {
        guard let code = note.object as? String,
              let module = ModuleRegistry.shared.modules.first(where: { $0.code == code }),
              let pane = module.settingsSpec?.view() else { return }
        if quickSettingsWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: pane))
            window.styleMask = [.titled, .closable]
            window.level = .floating
            window.isReleasedWhenClosed = false
            quickSettingsWC = NSWindowController(window: window)
            quickSettingsCode = code
        } else if quickSettingsCode != code {
            quickSettingsWC?.window?.contentViewController = NSHostingController(rootView: pane)
            quickSettingsCode = code
        }
        guard let window = quickSettingsWC?.window else { return }
        window.title = "\(module.displayCode)  \(module.name)"
        let size = NSSize(width: 520, height: 620)
        window.setContentSize(size)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(mouse.x - size.width / 2, visible.minX + 8),
                    visible.maxX - size.width - 8)
        let y = min(max(mouse.y - size.height - 12, visible.minY + 8),
                    visible.maxY - size.height - 8)
        window.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        quickSettingsWC?.showWindow(nil)
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout() {
        if aboutWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ToolboxAboutView()))
            window.title = "关于 Mac 工具箱"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            aboutWC = NSWindowController(window: window)
        }
        aboutWC?.showWindow(nil)
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct ToolboxAboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver").font(.system(size: 48))
            Text("Mac 工具箱").font(.title.bold())
            Text("已启用：" + ModuleRegistry.shared.modules.map(\.name).joined(separator: "、"))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
        .frame(width: 360, height: 220)
    }
}
