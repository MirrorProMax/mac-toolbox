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
        buildMainMenu()
    }

    /// 菜单栏 App（LSUIElement）默认没有主菜单，Cmd+W / Cmd+M / Cmd+C 等标准键等效
    /// 都由主菜单里的菜单项提供——没有主菜单窗口就收不到这些命令。这里补一份完整
    /// 主菜单：窗口命令 action 用 `performClose:` 等，target 留空走第一响应者链，
    /// 自动作用于 keyWindow。accessory 状态下菜单栏不显示，但键等效照常生效；
    /// 切 .regular（有窗口可见）时这套菜单才在屏幕顶部显形。
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App 菜单（第一个子菜单，系统按它注入「关于 / 隐藏 / 退出」）
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Mac 工具箱")
        appMenu.addItem(withTitle: "关于 Mac 工具箱", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 Mac 工具箱", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 Mac 工具箱", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 文件菜单：Cmd+W 关闭当前窗口（performClose 沿响应链到 keyWindow）
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 编辑菜单：让 SwiftUI 输入框能用 Cmd+C/V/X/A/Z 等标准编辑快捷键
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 窗口菜单：Cmd+M 最小化、缩放；系统会把窗口列表自动并入 windowsMenu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 首次使用默认开启开机启动（只执行一次，之后以系统状态为准）。
        LoginItemManager.applyFirstLaunchDefaultIfNeeded()

        // 由构建脚本生成的注册表装入本次编译包含的模块。
        GeneratedModules.install(into: ModuleRegistry.shared)

        menuBarController = MenuBarController(appDelegate: self)
        IgnoredAppsStore.shared.reload()

        // 独立图标由宿主统一管理；模块只声明 StatusItemSpec。
        // 创建时机由编号动态推导（见 hostIconCreationDelay），使屏幕从左到右
        // 恒为「模块编号升序 + 工具箱最右」——用户改编号时无需改调度代码。
        statusItemManager = StatusItemManager()

        // 独立图标右键 → 该模块的设置浮窗（如右键 #01-2 复位按钮直接看 #01-2 设置）。
        NotificationCenter.default.addObserver(
            self, selector: #selector(showQuickSettings(_:)),
            name: .toolboxQuickSettingsRequest, object: nil)

#if INCLUDE_STATUS_HELPERS
        // #07 四个图标是独立 helper App：把开关值镜像到共享 plist 供它们读取，
        // 拉起/回收 helper 进程，并接收图标点击弹出的 #07 设置请求。
        StatusHelperHost.shared.start()
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(statusIconOpenSettings(_:)),
                        name: Notification.Name(StatusBridge.openSettingsNotification), object: nil)
#endif

        // helper 进程异步入栏；宿主独立图标的创建时机按编号动态推导（见方法注释）。
        let delay = hostIconCreationDelay()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.statusItemManager?.start()
        }

        // 常规窗口被关闭（红点 / Cmd+W）时回收 .accessory 策略。
        // AppKit 只有 willClose 通知，触发时该窗口 isVisible 仍是 true，不能当作「还有
        // 可见窗口」的依据——否则误判导致不切回 accessory，Dock 运行指示灯一直亮着。
        // 处理时显式把正在关闭的窗口排除掉（菜单栏 toggleSettings 走 orderOut 不经过
        // 这里，它自己紧接着调了 updateActivationPolicy，无此问题）。
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification, object: nil)

        // 只启动声明了生命周期能力的模块。
        for module in ModuleRegistry.shared.modules(with: .lifecycle) {
            module.lifecycleSpec?.start()
        }
    }

    /// 宿主独立图标（statusItemSpecs）的创建延迟，按编号动态推导。
    ///
    /// 背景：NSStatusBar 把新图标插到最左，所以屏幕上「从左到右」= 创建顺序的逆序。
    /// 工具箱主图标最早创建 → 恒最右。要让其余图标按模块编号升序排列，
    /// 关键在于两类创建源的先后：
    /// - helper 图标（#07 等，独立进程）：由 StatusHelperHost 在启动时立刻拉起；
    /// - 宿主独立图标（statusItemSpecs，如复位按钮）：由本类创建，时机由本方法决定。
    ///
    /// 推导规则（host 指宿主独立图标，helper 指独立 helper 图标）：
    /// - 无 helper 图标 → 0，立即创建（无需等待谁）；
    /// - host 最小编号 < helper 最小编号 → host 应排在 helper 左侧 → 晚于 helper 入栏，
    ///   延迟 = helper 图标数 × 单个入栏耗时，让 helper 先上屏；
    /// - host 最小编号 > helper 最小编号 → host 应排在 helper 右侧 → 早于 helper 入栏，
    ///   延迟 0，立刻创建。
    ///
    /// 于是把某模块从 #01 改成 #08 时，它携带的图标会自动从「最后建」变成「最先建」，
    /// 无需改调度代码——这正是用户 2026-12-11 要求的「生成顺序动态化」。
    /// 注：helper 进程异步上屏，同一侧内的精确次序靠各源自身倒序（见两处 reversed）。
    private func hostIconCreationDelay() -> TimeInterval {
        let helperModules = ModuleRegistry.shared.modules.filter { $0 is StatusHelperProvider }
        let helperCount = helperModules.reduce(0) { total, module in
            total + ((module as? StatusHelperProvider)?.helperIndicatorCount ?? 0)
        }
        guard helperCount > 0 else { return 0 }

        let minHostCode = ModuleRegistry.shared.modules(with: .statusItem)
            .map(\.code).min()
        let minHelperCode = helperModules.map(\.code).min()
        guard let host = minHostCode, let helper = minHelperCode else { return 0 }

        if host < helper {
            // host 排在 helper 左侧，等 helper 全部入栏后再建（每个预留 0.3s）。
            return 0.3 * TimeInterval(helperCount)
        }
        return 0
    }

    func applicationWillTerminate(_ notification: Notification) {
        for module in ModuleRegistry.shared.modules(with: .lifecycle) {
            module.lifecycleSpec?.stop()
        }
        statusItemManager?.stop()
#if INCLUDE_STATUS_HELPERS
        StatusHelperHost.shared.stop()
        DistributedNotificationCenter.default().removeObserver(self)
#endif
        NotificationCenter.default.removeObserver(self)
    }

#if INCLUDE_STATUS_HELPERS
    /// #07 独立 helper 图标被点击：弹 #07 设置浮窗，并停在点中的那个页签。
    @objc private func statusIconOpenSettings(_ note: Notification) {
        // DistributedNotification 的 object 只能是字符串；兼容 NSNumber 以便进程内直接发。
        let tab: Int? = (note.object as? NSNumber)?.intValue
            ?? (note.object as? String).flatMap(Int.init)
        if let tab {
            UserDefaults.standard.set(tab, forKey: StatusBridge.settingsKey)
        }
        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest, object: "07")
    }
#endif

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
    /// 判断是否有可见常规窗口时，可显式排除一个正在关闭的窗口（willClose 时它仍 isVisible=true）。
    private func updateActivationPolicy(excluding closing: NSWindow? = nil) {
        let hasVisibleWindow = [settingsWC?.window, aboutWC?.window, quickSettingsWC?.window]
            .contains(where: { $0?.isVisible == true && $0 !== closing })
        guard hasVisibleWindow != showingRegularWindows else { return }
        showingRegularWindows = hasVisibleWindow
        NSApp.setActivationPolicy(hasVisibleWindow ? .regular : .accessory)
        Diag.log("activationPolicy → \(hasVisibleWindow ? ".regular（Dock 图标）" : ".accessory（隐藏 Dock 图标）")")
    }

    @objc private func windowWillClose(_ note: Notification) {
        guard let win = note.object as? NSWindow,
              [settingsWC?.window, aboutWC?.window, quickSettingsWC?.window]
                  .contains(where: { $0 === win }) else { return }
        updateActivationPolicy(excluding: win)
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

    /// 菜单栏图标左键三态（避免「设置窗口在后面看不见，点图标反而被关掉」的错觉）：
    /// - 未显示（或最小化）→ 打开；
    /// - 已显示但被**其它 App 的普通层级窗口**盖住 → 切到顶层（呼出语义优先；
    ///   其它 App 的置顶/浮层窗口不参与判断，它们常年压在上面不代表设置被盖住）；
    /// - 已显示且在顶层 → 关闭。
    @objc func toggleSettings() {
        guard let window = settingsWC?.window, window.isVisible, !window.isMiniaturized,
              !isCoveredByOtherAppsNormalWindow(window) else {
            showSettings()
            return
        }
        window.orderOut(nil)
        updateActivationPolicy()
    }

    /// 窗口是否被**其它 App 的普通层级**窗口盖住。判定用 CGWindowList 的实际渲染序
    ///（前台→后台）：排在目标窗口前面的「其它进程 + layer==0 + 帧相交」窗口才算盖住。
    /// 其它 App 的置顶/浮层（layer > 0）、菜单栏、Dock、以及本 App 自己的窗口都不参与判断；
    /// 查不到目标窗口（最小化 / 不在屏）按未盖住处理。
    private func isCoveredByOtherAppsNormalWindow(_ window: NSWindow) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let ourNumber = window.windowNumber
        let ourPID = ProcessInfo.processInfo.processIdentifier
        guard let ourIndex = list.firstIndex(where: {
            ($0[kCGWindowNumber as String] as? Int) == ourNumber
        }) else { return false }
        guard let bounds = list[ourIndex][kCGWindowBounds as String] as? [String: CGFloat],
              let ox = bounds["X"], let oy = bounds["Y"],
              let ow = bounds["Width"], let oh = bounds["Height"] else { return false }
        let ourFrame = CGRect(x: ox, y: oy, width: ow, height: oh)
        for info in list[..<ourIndex] {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int,
                  pid != ourPID,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"],
                  let w = b["Width"], let h = b["Height"],
                  w > 1, h > 1 else { continue }
            if CGRect(x: x, y: y, width: w, height: h).intersects(ourFrame) { return true }
        }
        return false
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
