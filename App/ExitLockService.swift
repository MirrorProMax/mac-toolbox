import AppKit
import ApplicationServices
import Foundation
import ServiceManagement

/// 退出锁功能封装：复用原模块的事件监听/看门狗/设置窗口，无独立菜单栏图标。
final class ExitLockService: NSObject, PreferencesCoordinator {
    static let shared = ExitLockService()

    private var settings: Settings!
    private var eventMonitor: EventMonitor!
    private var healthMonitor: HealthMonitor?
    private var bezel: BezelWindowController!
    private var preferencesWC: NSWindowController?
    private var permissionRetryTimer: DispatchSourceTimer?
    private var sessionIsActive = true
    private var pausedForExclusion = false

    private override init() { super.init() }

    func start() {
        guard settings == nil else { return }
        installObservers()
        settings = Settings()
        bezel = BezelWindowController()
        eventMonitor = EventMonitor(settings: settings, bezel: bezel)
        eventMonitor.setSessionActive(sessionIsActive)
        healthMonitor = HealthMonitor(eventMonitor: eventMonitor)
        healthMonitor?.isSessionActive = { [weak self] in self?.sessionIsActive ?? false }
        healthMonitor?.start()
        eventMonitor.onRunningStateChanged = { _ in }
        requestPermissionsIfNeeded()
        syncTapState()
    }

    func stop() {
        permissionRetryTimer?.cancel()
        permissionRetryTimer = nil
        healthMonitor?.stop()
        eventMonitor?.stop()
        removeObservers()
        settings = nil
    }

    func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let running = eventMonitor?.isRunning ?? false
        let title = NSMenuItem(title: "退出锁 v\(appVersionString()) — \(running ? "保护中" : "未运行")", action: nil, keyEquivalent: "")
        title.isEnabled = false
        items.append(title)
        items.append(item("打开设置…", #selector(openPreferences)))
        items.append(item("打开诊断日志", #selector(openDiagnosticLog)))
        return items
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    // MARK: - PreferencesCoordinator

    func reevaluateTapState() { syncTapState() }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            if service.status != .enabled { try service.register() }
        } else if service.status == .enabled {
            try service.unregister()
        }
    }

    func displayName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }

    // MARK: - tap 状态（简化自原 AppDelegate，保留会话/排除/权限逻辑）

    private func syncTapState() {
        guard sessionIsActive else {
            if eventMonitor?.isRunning == true { eventMonitor.stop() }
            return
        }
        guard eventMonitor != nil, settings != nil else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let excluded = settings.isExcluded(bundleID: front?.bundleIdentifier)
        let shouldRun = settings.enabled && !excluded
        pausedForExclusion = excluded && settings.enabled

        if shouldRun {
            if !eventMonitor.isRunning { _ = eventMonitor.start() }
            if eventMonitor.isRunning {
                permissionRetryTimer?.cancel()
                permissionRetryTimer = nil
            } else if permissionRetryTimer == nil {
                startPermissionRetry()
            }
        } else {
            if eventMonitor.isRunning { eventMonitor.stop() }
            permissionRetryTimer?.cancel()
            permissionRetryTimer = nil
        }
    }

    private func startPermissionRetry() {
        permissionRetryTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var attempts = 0
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            attempts += 1
            if AXIsProcessTrusted() {
                self.syncTapState()
                self.permissionRetryTimer?.cancel()
                self.permissionRetryTimer = nil
            } else if attempts >= 30 {
                self.permissionRetryTimer?.cancel()
                self.permissionRetryTimer = nil
            }
        }
        timer.resume()
        permissionRetryTimer = timer
    }

    private func requestPermissionsIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: - 通知

    private func installObservers() {
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(sessionResign), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        wc.addObserver(self, selector: #selector(sessionBecome), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        wc.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        wc.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func removeObservers() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func sessionResign() {
        guard sessionIsActive else { return }
        sessionIsActive = false
        eventMonitor?.setSessionActive(false)
        permissionRetryTimer?.cancel()
        permissionRetryTimer = nil
        if eventMonitor?.isRunning == true { eventMonitor.stop() }
    }

    @objc private func sessionBecome() {
        guard !sessionIsActive else { return }
        sessionIsActive = true
        eventMonitor?.setSessionActive(true)
        bezel?.rebuild()
        syncTapState()
    }

    @objc private func didWake() {
        guard sessionIsActive, eventMonitor != nil, settings != nil else { return }
        bezel?.rebuild()
        eventMonitor.restart()
    }

    @objc private func screenChanged() {
        guard sessionIsActive else { return }
        bezel?.adaptToScreenChange()
        syncTapState()
    }

    @objc private func frontChanged() { syncTapState() }

    // MARK: - 菜单动作

    /// 供总设置窗口调用。
    func showPreferences() { openPreferences() }

    /// 供总设置窗口调用。
    func showDiagnosticLog() { openDiagnosticLog() }

    @objc private func openPreferences() {
        guard let settings else { return }
        if preferencesWC == nil {
            let vc = PreferencesViewController(settings: settings, coordinator: self)
            let window = NSWindow(contentViewController: vc)
            window.title = "退出锁设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 480, height: 560))
            window.center()
            preferencesWC = NSWindowController(window: window)
        }
        preferencesWC?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openDiagnosticLog() {
        DiagnosticLog.ensureFileExists()
        let url = DiagnosticLog.logFileURL
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
