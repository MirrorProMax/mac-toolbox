import AppKit
import CoreGraphics // CGEvent / CGEventTap 类型
import ApplicationServices // AXIsProcessTrusted — 主动型 tap(拦截并吞掉 ⌘Q)需「辅助功能」权限
import ServiceManagement // SMAppService.mainApp — 登录自启(系统为唯一真值来源)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    var settings: Settings!
    private var eventMonitor: EventMonitor!
    /// 看门狗:周期校验事件 tap 是否仍启用,异常则自动重启(借鉴 v2 健壮性改进)。
    private var healthMonitor: HealthMonitor?
    private var bezel: BezelWindowController!

    private var warningMenuItem: NSMenuItem?
    private var permissionRetryTimer: DispatchSourceTimer?
    /// 当前是否因"前台 App 在排除列表"而暂停保护。
    /// 用于区分状态栏图标的"暂停"与"未授权辅助功能"。
    private var pausedForExclusion = false
    /// 偏好设置窗口控制器(懒加载,保留引用以便重复打开复用)
    private var preferencesWC: NSWindowController?

    /// 诊断探针(DIAG):全局被动鼠标监听,只记录不拦截(不影响任何事件流)。
    /// 用于排查「切屏/全屏后其它 App 内控件点不了」:
    /// 每次左键按下记录 位置 / 修饰键 / 前台 App / 本工具 bezel 窗口状态。
    private var diagnosticMouseMonitor: Any?

    /// 当前登录会话是否活动(快速用户切换的会话感知开关)。
    /// - 默认 true;若 App 在非活动会话启动,`sessionDidResignActive` 会在
    ///   `willFinishLaunching` 之后、`didFinishLaunching` 之前送达并将它置为 false。
    /// - 会话非活动期间,`syncTapState()` 与所有重建路径都被它拦截,绝不创建/重建 tap。
    private var sessionIsActive = true

    // MARK: - 生命周期

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 会话观察者必须在这里注册:Apple 明确说明,若 App 在非活动会话启动,
        // sessionDidResignActiveNotification 会在 willFinishLaunching 之后、
        // didFinishLaunching 之前送达 —— 注册晚了就收不到,会在非活动会话里错误地创建 tap。
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(
            self,
            selector: #selector(sessionDidResignActive(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification,
            object: nil
        )
        wc.addObserver(
            self,
            selector: #selector(sessionDidBecomeActive(_:)),
            name: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil
        )
        // 同类静默失效兜底:睡眠唤醒、显示器变化都会杀 tap,走「拆除 + 重建」恢复路径。
        wc.addObserver(
            self,
            selector: #selector(workspaceDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        // 显示器变化通知在默认通知中心(不是 NSWorkspace.shared)。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        // 排除列表策略:前台 App 切换时重估 tap。
        wc.addObserver(
            self,
            selector: #selector(frontAppChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        DiagnosticLog.log("启动:willFinishLaunching 完成会话/唤醒/屏幕/前台通知注册")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = Settings()
        bezel = BezelWindowController()
        eventMonitor = EventMonitor(settings: settings, bezel: bezel)
        // 把「当前会话是否活动」同步给 eventMonitor —— 若 App 在非活动会话启动,
        // 此时 sessionIsActive 已被会话通知置为 false,eventMonitor 据此拒绝创建 tap。
        eventMonitor.setSessionActive(sessionIsActive)

        // 启动看门狗:周期校验 tap 健康,异常自动重启(参考项目 dudukee/SlowQuit 的 HealthMonitor 思路)。
        // 并注入会话判定:会话非活动期间跳过巡检,绝不 restart()。
        healthMonitor = HealthMonitor(eventMonitor: eventMonitor)
        healthMonitor?.isSessionActive = { [weak self] in self?.sessionIsActive ?? false }
        healthMonitor?.start()

        setupStatusItem()
        // 监听 tap 运行状态变化,刷新菜单栏图标与提示项(权限失败/成功都会回调)
        eventMonitor.onRunningStateChanged = { [weak self] isRunning in
            self?.updateRunningUI(isRunning: isRunning)
        }
        requestPermissionsIfNeeded()
        DiagnosticLog.log("启动:didFinishLaunching,初始 sessionIsActive=\(sessionIsActive)")

        // 依据 总开关 + 排除列表 统一决定 tap 是否运行(取代原先"启动即强开")
        syncTapState()
        startDiagnosticMouseMonitor()
    }

    /// 诊断探针(DIAG):被动监听全局左键按下,仅记录不改事件。
    /// - 修饰键单独列出:若 ⌘ 在"没按 ⌘ 的点击"里出现,即修饰键卡住的铁证。
    /// - 同时打印 bezel 状态:若点击时本工具有"可见"窗口 → 浮层遮挡的直接证据。
    private func startDiagnosticMouseMonitor() {
        diagnosticMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self = self else { return }
            let loc = NSEvent.mouseLocation
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "(未知)"
            let f = event.modifierFlags
            var mods: [String] = []
            if f.contains(.command) { mods.append("⌘") }
            if f.contains(.shift) { mods.append("⇧") }
            if f.contains(.option) { mods.append("⌥") }
            if f.contains(.control) { mods.append("⌃") }
            let modStr = mods.isEmpty ? "无" : mods.joined()
            let wins = self.bezel.diagnosticWindowStates()
            let screen = NSScreen.screens.first(where: { $0.frame.contains(loc) })?.localizedName ?? "(未知)"
            // 系统键态表视角的修饰键:与事件自带 flags 对照,判断是否有"⌘ 卡住"的失步。
            let sysFlags = CGEventSource.flagsState(.combinedSessionState)
            var sysMods: [String] = []
            if sysFlags.contains(.maskCommand) { sysMods.append("⌘") }
            if sysFlags.contains(.maskShift) { sysMods.append("⇧") }
            if sysFlags.contains(.maskAlternate) { sysMods.append("⌥") }
            if sysFlags.contains(.maskControl) { sysMods.append("⌃") }
            let sysStr = sysMods.isEmpty ? "无" : sysMods.joined()
            let tapState = "tap运行=\(self.eventMonitor.isRunning)"
            DiagnosticLog.log("[DIAG] 鼠标左击 位置=( \(Int(loc.x)),\(Int(loc.y)) ) 屏幕=\(screen) 事件修饰键=\(modStr) 系统修饰键=\(sysStr) 前台App=\(front) \(tapState) 本工具窗口=\(wins)")
        }
        DiagnosticLog.log("[DIAG] 被动鼠标监听已安装(仅记录,不拦截)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        if let monitor = diagnosticMouseMonitor {
            NSEvent.removeMonitor(monitor)
            diagnosticMouseMonitor = nil
        }
        DiagnosticLog.log("退出:已移除通知观察者与诊断鼠标监听")
    }

    // MARK: - 登录会话感知(快速用户切换)

    /// 会话切出(快速用户切换到别的用户):彻底拆除 tap,进入「非活动」态。
    @objc private func sessionDidResignActive(_ notification: Notification) {
        // 幂等:可能因启动顺序重复收到。
        guard sessionIsActive else { return }
        sessionIsActive = false
        DiagnosticLog.log("会话失活:sessionDidResignActive —— 拆除 tap、挂起看门狗、停止授权轮询")
        // eventMonitor 在 willFinishLaunching 阶段可能尚未创建(启动顺序坑),故用可选链。
        eventMonitor?.setSessionActive(false)
        // 会话非活动期间无需授权轮询(避免其回调触发 syncTapState 噪音)。
        permissionRetryTimer?.cancel()
        permissionRetryTimer = nil
        updateRunningUI(isRunning: false)
    }

    /// 会话切回(用户切回本用户):置活动态,重建 tap 与 bezel,恢复看门狗。
    @objc private func sessionDidBecomeActive(_ notification: Notification) {
        guard !sessionIsActive else { return }
        sessionIsActive = true
        DiagnosticLog.log("会话恢复:sessionDidBecomeActive —— 重建 bezel 与 tap、恢复看门狗")
        eventMonitor?.setSessionActive(true)
        // 旧 NSWindow 属于旧会话,不可复用,必须重建(在当前会话/屏幕下)。
        bezel?.rebuild()
        // syncTapState 会按「总开关 + 排除列表」决定是否重建 tap,并回调刷新图标。
        syncTapState()
        updateRunningUI(isRunning: eventMonitor?.isRunning ?? false)
    }

    /// 睡眠唤醒:系统会静默杀死 tap,走「拆除 + 重建」恢复路径。
    @objc private func workspaceDidWake(_ notification: Notification) {
        DiagnosticLog.log("系统唤醒:尝试从 tap 静默失效中恢复")
        recoverAfterEnvironmentChange(reason: "睡眠唤醒", rebuildTap: true)
    }

    /// 显示器参数变化:只把 bezel 重新定位到当前屏幕,不重建窗口、不拆建 tap。
    /// 这里曾因"显示器变化可能杀 tap"而全量 restart tap,但真机日志证明 tap 从未被停用;
    /// 反复拆建 active tap(断多屏/切全屏时同一秒可达 3~4 次)会制造事件流瞬态异常,
    /// 表现为其它 App(尤其 Electron)控件点不了。tap 真失效时由 handle 自恢复 + 看门狗兜底。
    @objc private func screenParametersChanged(_ notification: Notification) {
        DiagnosticLog.log("显示器参数变化:仅重定位 bezel,不动 tap")
        recoverAfterEnvironmentChange(reason: "显示器变化", rebuildTap: false)
    }

    /// 环境变化(唤醒 / 显示器变化)后的统一恢复入口。
    /// - Parameter rebuildTap: 睡眠唤醒=true(系统确会杀 tap);显示器变化=false(只重定位 bezel)。
    private func recoverAfterEnvironmentChange(reason: String, rebuildTap: Bool) {
        guard sessionIsActive else {
            DiagnosticLog.log("环境变化(\(reason)):会话非活动,跳过恢复")
            return
        }
        // 启动早期依赖未就绪时直接返回。
        guard eventMonitor != nil, settings != nil else { return }
        DiagnosticLog.log("[DIAG] \(reason) 触发恢复: rebuildTap=\(rebuildTap) tap运行=\(eventMonitor.isRunning) 窗口状态=\(bezel.diagnosticWindowStates())")

        // bezel:显示器变化只需重新定位(窗口对象保持稳定,不销毁重建);
        // 真正的会话切换仍由 sessionDidBecomeActive 走 rebuild()。
        if rebuildTap {
            bezel?.rebuild()
        } else {
            bezel?.adaptToScreenChange()
        }

        let front = NSWorkspace.shared.frontmostApplication
        let excluded = settings.isExcluded(bundleID: front?.bundleIdentifier)
        if !rebuildTap {
            // 显示器变化:不主动拆建 tap,仅按开关/排除列表校正状态。
            // 若 tap 真被停用,handle 的 tapDisabled 分支与看门狗会各自恢复。
            syncTapState()
        } else if settings.enabled && !excluded {
            eventMonitor?.restart()   // 睡眠唤醒:彻底拆除后从零重建
        } else if eventMonitor.isRunning {
            eventMonitor.stop()
        }
        updateRunningUI(isRunning: eventMonitor?.isRunning ?? false)
    }

    /// App 切回前台时,重新评估 tap 是否应运行(权限刚到位 / 旧实例被杀 / 离开排除 App 等),
    /// 用户从系统设置授权完返回本工具时不需要手动重启。
    func applicationDidBecomeActive(_ notification: Notification) {
        syncTapState()
    }

    /// 运行中再次点击 App 本体(.app / 在 Finder 双击已运行的 bundle)时,
    /// launchd 会向已存在的实例转发 reopen 事件。直接弹出设置窗口,更人性化。
    /// 返回 true 表示由我们接管这次 reopen(不需要系统再开默认窗口)。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPreferences()
        return true
    }

    // MARK: - 排除列表(白名单反面:这些 App 不保护)

    /// 依据 总开关(settings.enabled)与 当前前台 App 是否在排除列表,统一决定 tap 运行态。
    /// - 前台 App 在排除列表 → 完全停止 tap(Q 键等恢复正常);
    /// - 否则且已开启 → 确保 tap 运行;
    /// - 权限未到位 → 启动有限次轮询,授权一到位自动恢复。
    private func syncTapState() {
        // 会话非活动:绝不启动/重建 tap(核心闸门)。若因故仍有运行中的 tap,先彻底停掉。
        guard sessionIsActive else {
            if eventMonitor?.isRunning == true { eventMonitor.stop() }
            DiagnosticLog.log("syncTapState:会话非活动,不启动/重建 tap")
            return
        }
        // 启动早期(通知早于 didFinishLaunching)依赖可能尚未就绪,直接返回。
        guard eventMonitor != nil, settings != nil else { return }

        let front = NSWorkspace.shared.frontmostApplication
        let excluded = settings.isExcluded(bundleID: front?.bundleIdentifier)
        let shouldRun = settings.enabled && !excluded
        pausedForExclusion = excluded && settings.enabled

        if shouldRun {
            if !eventMonitor.isRunning {
                _ = eventMonitor.start()
            }
            if eventMonitor.isRunning {
                permissionRetryTimer?.cancel()
                permissionRetryTimer = nil
            } else if permissionRetryTimer == nil {
                startPermissionRetry()
            }
        } else {
            if eventMonitor.isRunning {
                eventMonitor.stop()
            }
            // 暂停/关闭期间无需轮询授权
            permissionRetryTimer?.cancel()
            permissionRetryTimer = nil
        }
    }

    @objc private func frontAppChanged(_ notification: Notification) {
        syncTapState()
    }

    /// 由 Bundle ID 反查可读的 App 名称,查不到则回退显示 Bundle ID。
    func appName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            // 优先 SF Symbol(锁图标,Dark/Light 自动适配);不可用时回退 emoji
            button.image = statusSymbolImage(symbolName: "lock.fill", emoji: "🔒")
            button.toolTip = "Mac退出锁 — Cmd+Q 防误触"
        }
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // 顶部展示版本号(读取自 Info.plist,与 git 标签 v1/v2 对齐)
        let versionItem = NSMenuItem(title: "Mac退出锁 v\(appVersionString())", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        menu.addItem(.separator())

        // 所有设置(启用开关 / 长按时长 / 登录自启 / 排除列表)统一在"设置"窗口里管理
        let prefs = NSMenuItem(
            title: "设置…",
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        prefs.target = self
        menu.addItem(prefs)

        // 诊断日志:非开发用户真机复现问题时,用 Finder 直接定位日志文件,便于发回。
        let openLog = NSMenuItem(
            title: "打开诊断日志",
            action: #selector(openDiagnosticLog),
            keyEquivalent: ""
        )
        openLog.target = self
        menu.addItem(openLog)

        menu.addItem(.separator())

        // 注意:不要给 quit 加 keyEquivalent = "q",否则菜单打开时按 Cmd+Q 会绕过防误触
        let quit = NSMenuItem(
            title: "退出 Mac退出锁",
            action: #selector(quitApp),
            keyEquivalent: ""
        )
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    /// 打开 / 聚焦偏好设置窗口(懒创建,复用同一实例)。
    @objc private func openPreferences() {
        if preferencesWC == nil {
            let vc = PreferencesViewController(settings: settings, coordinator: self)
            let window = NSWindow(contentViewController: vc)
            window.title = "Mac退出锁 设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 480, height: 560))
            window.center()
            preferencesWC = NSWindowController(window: window)
        }
        preferencesWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - PreferencesCoordinator

    /// 对应"设置"窗口的回调:设置变更后重新评估 tap 是否应运行。
    func reevaluateTapState() {
        syncTapState()
    }

    func displayName(for bundleID: String) -> String {
        appName(for: bundleID)
    }

    /// 设置登录自启(以系统 SMAppService 状态为唯一真值来源)。
    func setLaunchAtLogin(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled { try service.register() }
        } else {
            if service.status == .enabled { try service.unregister() }
        }
    }

    /// 根据 tap 是否成功运行刷新菜单栏:图标 + 提示项。
    /// - 成功:锁图标 (lock.fill),移除(若有)授权提示项
    /// - 失败:警示锁图标 (exclamationmark.lock),菜单首项插入「未授权输入监控」提示项
    private func updateRunningUI(isRunning: Bool) {
        // 启动早期(通知早于 didFinishLaunching)UI 尚未就绪,直接返回。
        guard statusItem != nil, settings != nil else { return }
        // 图标:Dark/Light 自动适配;SF Symbol 不可用时回退 emoji
        if let button = statusItem.button {
            let symbol: String
            let emoji: String
            let tooltip: String
            if isRunning {
                symbol = "lock.fill"; emoji = "🔒"
                tooltip = "Mac退出锁 — Cmd+Q 防误触"
            } else if !sessionIsActive {
                // 会话已切出:中性状态,不显示"未授权"误报。
                symbol = "moon.zzz.fill"; emoji = "🌙"
                tooltip = "Mac退出锁 — 当前登录会话已切出,切回后自动恢复"
            } else if pausedForExclusion {
                symbol = "lock.slash.fill"; emoji = "⏸️"
                tooltip = "Mac退出锁 — 已暂停:当前 App 在排除列表"
            } else if !settings.enabled {
                symbol = "lock.slash.fill"; emoji = "⏸️"
                tooltip = "Mac退出锁 — Cmd+Q 防误触已关闭"
            } else {
                symbol = "exclamationmark.lock"; emoji = "⚠️"
                tooltip = "Mac退出锁 — 未授权辅助功能,点菜单前往设置"
            }
            button.image = statusSymbolImage(symbolName: symbol, emoji: emoji)
            button.toolTip = tooltip
        }

        guard let menu = statusItem.menu else { return }
        // 仅"未运行 + 非排除 + 已开启 + 会话活动"才显示未授权警示;暂停/关闭/会话切出不显示
        let showWarning = !isRunning && !pausedForExclusion && settings.enabled && sessionIsActive
        if showWarning {
            if warningMenuItem == nil {
                let item = NSMenuItem(
                    title: "⚠️ 未授权辅助功能 · 点此前往设置",
                    action: #selector(openAccessibilitySettings),
                    keyEquivalent: ""
                )
                item.target = self
                warningMenuItem = item
            }
            // item.menu == nil 表示尚未插入菜单,避免重复插入
            if let item = warningMenuItem, item.menu == nil {
                menu.insertItem(item, at: 0)
            }
        } else {
            if let item = warningMenuItem, item.menu != nil {
                menu.removeItem(item)
            }
        }
    }

    /// 菜单栏提示项点击:跳转系统设置「隐私与安全性 → 辅助功能」
    /// 注意:本工具用 .defaultTap 主动拦截并吞掉 ⌘Q(修改事件流),属于"主动型 tap",
    /// 对应的是「辅助功能 (Accessibility)」权限,不是「输入监控 (Input Monitoring)」。
    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 取菜单栏状态图标:优先 SF Symbol,不可用时(老系统/缺失符号)回退 emoji 现画图。
    /// - SF Symbol 图设为 template,随菜单栏明暗自动反色;
    /// - emoji 回退图保留原色,失败态(⚠️)更醒目。
    private func statusSymbolImage(symbolName: String, emoji: String) -> NSImage {
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            img.isTemplate = true
            return img
        }
        return emojiImage(emoji)
    }

    /// 把单个 emoji 现画成 NSImage(用于 SF Symbol 不可用时回退)。
    private func emojiImage(_ emoji: String) -> NSImage {
        let font = NSFont.systemFont(ofSize: 18)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let str = NSAttributedString(string: emoji, attributes: attrs)
        let size = str.size()
        let img = NSImage(size: size)
        img.lockFocus()
        str.draw(at: .zero)
        img.unlockFocus()
        return img
    }

    // MARK: - 权限引导

    /// 启动后若辅助功能尚未授权,tap 创建会失败。轮询 AXIsProcessTrusted(),
    /// 一旦用户授权即自动重建 tap,无需手动重启 App。最多约 60s(30 次 × 2s)后自动停止。
    private func startPermissionRetry() {
        permissionRetryTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var attempts = 0
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            attempts += 1
            if AXIsProcessTrusted() {
                self.syncTapState() // 重新评估:若前台非排除 App 则启动 tap
                self.permissionRetryTimer?.cancel()
                self.permissionRetryTimer = nil
                NSLog("[MacExitLock] 检测到辅助功能已授权,tap 已恢复")
            } else if attempts >= 30 {
                self.permissionRetryTimer?.cancel()
                self.permissionRetryTimer = nil
                NSLog("[MacExitLock] 输入监控 60s 内未授权,停止自动重试(授权后点菜单或重开本工具即可)")
            }
        }
        timer.resume()
        permissionRetryTimer = timer
    }

    private func requestPermissionsIfNeeded() {
        // 本工具用 .defaultTap 主动拦截并吞掉 ⌘Q(CGEventTap 回调返回 nil = 修改事件流),
        // 属于"主动型 tap"。按 Apple TCC 规则,主动型 tap 对应「辅助功能 (Accessibility)」
        // 权限(系统设置 → 隐私与安全性 → 辅助功能),而非「输入监控 (Input Monitoring)」
        // —— 后者只覆盖 .listenOnly 被动监听。这是之前一直"未授权"的真正根因。
        if AXIsProcessTrusted() {
            NSLog("[MacExitLock] 辅助功能已授权")
            return
        }
        // 仅未授权时弹一次系统「辅助功能」授权框(系统会记住选择,不会循环弹)
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        NSLog("[MacExitLock] 请到「系统设置 → 隐私与安全性 → 辅助功能」勾选本 App 后重启")
    }

    // MARK: - 菜单动作

    /// 菜单「打开诊断日志」:确保日志文件存在,并在 Finder 中定位选中它。
    /// 面向非开发用户 —— 复现问题后可直接把该文件发回。
    @objc private func openDiagnosticLog() {
        DiagnosticLog.ensureFileExists()
        let url = DiagnosticLog.logFileURL
        DiagnosticLog.log("用户从菜单打开诊断日志:\(url.path)")
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

extension AppDelegate: PreferencesCoordinator {}