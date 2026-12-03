import AppKit
import ApplicationServices
import Foundation

/// 设置面板与功能服务之间的回调契约。
/// 面板只改 Settings / 请求动作，是否真正影响事件监听由服务裁决。
protocol PreferencesCoordinator: AnyObject {
    /// 启用开关 / 长按时长 / 排除列表 变更后重新评估 tap 是否应运行。
    func reevaluateTapState()
    /// 由 Bundle ID 反查可读 App 名称。
    func displayName(for bundleID: String) -> String
}

/// 退出锁功能封装：复用原模块的事件监听/看门狗，设置面板在总设置窗口里。
final class ExitLockService: NSObject, PreferencesCoordinator {
    static let shared = ExitLockService()

    private var settings: Settings!
    private var eventMonitor: EventMonitor!
    private var healthMonitor: HealthMonitor?
    private var bezel: BezelWindowController!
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
        // 启动不主动弹授权框：macOS 15 对未授权的辅助功能访问会反复弹
        // 「设备控制和数据访问」，用户点「拒绝」也拦不住。授权入口统一放在设置面板。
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
        let running = eventMonitor?.isRunning ?? false
        return [
            .info("退出锁 · \(running ? "保护中" : "已关闭")"),
            .action("打开诊断日志", target: self, action: #selector(openDiagnosticLog)),
        ]
    }

    // MARK: - PreferencesCoordinator

    func reevaluateTapState() { syncTapState() }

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

    /// 用户显式请求授权（设置面板点「去授权」时调用）。未授权期间不自动调用。
    func requestPermission() {
        guard !AXIsProcessTrusted() else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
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
        // 与 sessionBecome/screenChanged 一致走 syncTapState：直接 restart 会绕过
        // 总开关与排除列表——关掉功能后唤醒 tap 会被重建（菜单误显「保护中」），
        // 前台是排除 App（如虚拟机）时主动型 tap 也会被错误恢复。
        syncTapState()
    }

    @objc private func screenChanged() {
        guard sessionIsActive else { return }
        bezel?.adaptToScreenChange()
        syncTapState()
    }

    @objc private func frontChanged() { syncTapState() }

    // MARK: - 菜单动作

    func showDiagnosticLog() { openDiagnosticLog() }

    @objc private func openDiagnosticLog() {
        DiagnosticLog.ensureFileExists()
        let url = DiagnosticLog.logFileURL
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
