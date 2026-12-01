import AppKit
import SwiftUI

final class ToolkitAppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var adaptiveIcon: AdaptiveCenterStatusItem?
    private var settingsWC: NSWindowController?
    private var aboutWC: NSWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 偏好默认值先固化，避免首次启动时的开关状态不一致。
        Preferences.registerAdaptiveCenterDefault()
        Preferences.registerWindowAreaDefaults()
        Preferences.registerIgnoredAppsDefault()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarController = MenuBarController(appDelegate: self)

        // 三个本地服务：媒体助手与退出锁共享主菜单栏，不各自创建图标。
        MediaAssistantService.shared.start()
        ExitLockService.shared.start()

        // 「自适应居中」开启时单独增加一个图标；关闭时移除。
        updateAdaptiveIcon()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(adaptiveDidChange),
            name: .toolboxAdaptiveCenterDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(adaptiveDidChange),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        MediaAssistantService.shared.stop()
        ExitLockService.shared.stop()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: - 自适应居中独立图标

    @objc private func adaptiveDidChange() {
        updateAdaptiveIcon()
    }

    private func updateAdaptiveIcon() {
        let enabled = Preferences.adaptiveCenter
        AdaptiveCenterManager.shared.setEnabled(enabled)
        if enabled && adaptiveIcon == nil {
            adaptiveIcon = AdaptiveCenterStatusItem()
        } else if !enabled && adaptiveIcon != nil {
            adaptiveIcon?.remove()
            adaptiveIcon = nil
        }
    }

    // MARK: - 窗口

    @objc func showSettings() {
        IgnoredAppsStore.shared.reload()
        if settingsWC == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            window.title = "Mac 工具箱设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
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

/// 自适应居中独立菜单栏图标：仅在开关打开时存在。
private final class AdaptiveCenterStatusItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    init() {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if let image = NSImage(systemSymbolName: "circle.grid.2x2", accessibilityDescription: "自适应居中")?
            .withSymbolConfiguration(config) {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "居中"
        }
        item.button?.toolTip = "自适应居中已开启 · 点击复位当前窗口，右键关闭"

        let menu = NSMenu()
        let resetItem = NSMenuItem(title: "复位当前窗口", action: #selector(resetWindowFromAdaptiveIcon), keyEquivalent: "")
        resetItem.target = self
        let off = NSMenuItem(title: "关闭自适应居中", action: #selector(disable), keyEquivalent: "")
        off.target = self
        menu.items = [resetItem, .separator(), off]
        item.menu = menu

        // 左键点击直接复位；右键仍由 item.menu 处理。
        item.button?.sendAction(on: [.leftMouseUp])
        item.button?.target = self
        item.button?.action = #selector(resetWindowFromAdaptiveIcon)
    }

    @objc private func resetWindowFromAdaptiveIcon() {
        WindowManager.adjustCurrentWindow()
    }

    @objc private func disable() {
        Preferences.setAdaptiveCenter(false)
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }
}

struct ToolkitAboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "toolbox").font(.system(size: 48))
            Text("Mac 工具箱").font(.title.bold())
            Text("窗口复位 · 媒体助手 · 退出锁 · PDF 宽度对齐 · Safari 图片保存")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text("菜单栏单一入口，把常用小工具聚合成一套功能。")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
        .frame(width: 340, height: 220)
    }
}
