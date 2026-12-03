import AppKit

/// #07 解锁连 HomePod：系统解锁（或唤醒）后把默认音频输出切到 HomePod。
///
/// 与 #02-4「掉线自动切回」语义不同：#02-4 只在「曾是默认 → 掉线 → 重现」时恢复，
/// 用户手动切走就放弃；#07 是解锁后无条件接管——解锁等于回到电脑，输出就该回 HomePod。
/// 设备查找与切换复用 `AudioMonitor` 的 CoreAudio 实现，不重复造轮子。
final class HomePodConnectService {
    static let shared = HomePodConnectService()
    private init() {}

    /// AirPlay 设备在解锁后要等几秒才会出现在 CoreAudio 设备列表里，
    /// 依次重试这些延迟，期间任意一次命中（已是 HomePod 或切换成功）即停。
    private let retryDelays: [Double] = [1.0, 2.5, 5.0]

    private var observersInstalled = false
    private var appObserverInstalled = false
    private var pendingWork: [DispatchWorkItem] = []

    // MARK: - 生命周期（#07 lifecycleSpec 调用）

    func start() {
        installObservers()
        installAppObserver()
        Diag.log("解锁连HomePod：监听已启动（解锁/唤醒后自动切到 HomePod；App 触发 \(Preferences.homepodAppTriggerApps.count) 个）")
    }

    func stop() {
        cancelPending()
        removeObservers()
        removeAppObserver()
        Diag.log("解锁连HomePod：监听已停止")
    }

    // MARK: - 状态

    /// 当前默认输出设备名（用于菜单 / 设置展示）。
    var currentOutputName: String {
        DisplayAudioGate.currentOutput().name
    }

    /// 选定的目标名；空 = 任意 HomePod。
    private var targetName: String { Preferences.homepodConnectTargetName }

    /// HomePod 经 AirPlay 投到 Mac 时，CoreAudio 里的设备名通常是「AirPlay」
    /// 而不是「HomePod」，两者都要认。
    private let homePodNameHints = ["HomePod", "AirPlay"]

    /// 设备名是否符合当前选定目标。
    func matchesTarget(_ name: String) -> Bool {
        let target = targetName
        if target.isEmpty { return homePodNameHints.contains { name.contains($0) } }
        return name == target || name.contains(target)
    }

    /// 当前默认输出是否已连上选定目标。
    var isCurrentTarget: Bool {
        matchesTarget(currentOutputName)
    }

    /// 系统当前可见的全部输出设备名（供选择器用）。
    func availableSources() -> [String] {
        AudioMonitor.shared.allOutputDeviceNames()
    }

    /// 立即连上选定的 HomePod。优先精确切到选定设备；
    /// 选定为「任意」时依次尝试 HomePod / AirPlay 命名。
    @discardableResult
    func connectNow() -> Bool {
        let target = targetName
        if !target.isEmpty {
            if AudioMonitor.shared.switchToDevice(named: target) {
                Diag.log("解锁连HomePod：默认输出已切到 \(target)")
                return true
            }
        } else {
            for hint in homePodNameHints where AudioMonitor.shared.switchToDevice(named: hint) {
                Diag.log("解锁连HomePod：默认输出已切到「\(hint)」设备（HomePod 路由）")
                return true
            }
        }
        Diag.log("解锁连HomePod：未找到目标设备（目标=\(target.isEmpty ? "任意 HomePod" : target)），当前可见输出：\(AudioMonitor.shared.allOutputDeviceNames().joined(separator: "、"))。注意：AirPlay 设备只在活跃时可见，切走后需用设置里的系统路由选择器重连。")
        return false
    }

    /// 立即连上的结果说明（供设置面板内联展示）。
    func connectNowWithResult() -> String {
        if connectNow() { return "已切换：\(currentOutputName)" }
        let visible = availableSources()
        return visible.isEmpty
            ? "目标不在线（设备列表为空），用下方系统路由选择器重连"
            : "目标不在线。当前可见：\(visible.joined(separator: "、"))"
    }

    // MARK: - 解锁 / 唤醒入口

    private func handleUnlock() {
        guard Preferences.homepodConnectOnUnlock else { return }
        cancelPending()
        for delay in retryDelays {
            let work = DispatchWorkItem { [weak self] in
                guard let self, Preferences.homepodConnectOnUnlock else { return }
                guard !self.isCurrentTarget else { return }   // 已是 HomePod，不折腾
                _ = self.connectNow()
            }
            pendingWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func cancelPending() {
        pendingWork.forEach { $0.cancel() }
        pendingWork.removeAll()
    }

    // MARK: - 通知观察

    private func installObservers() {
        guard !observersInstalled else { return }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(unlockEvent),
                       name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(unlockEvent),
                       name: NSWorkspace.screensDidWakeNotification, object: nil)
        // 解锁通知必须走 DistributedNotificationCenter（与 #02 / #03 一致）。
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(unlockEvent),
            name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        observersInstalled = true
    }

    private func removeObservers() {
        guard observersInstalled else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        observersInstalled = false
    }

    @objc private func unlockEvent() {
        handleUnlock()
    }

    // MARK: - App 触发（前台切到列表里的 App → 切目标输出）

    private func installAppObserver() {
        guard !appObserverInstalled else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        appObserverInstalled = true
    }

    private func removeAppObserver() {
        guard appObserverInstalled else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        appObserverInstalled = false
    }

    @objc private func appActivated(_ note: Notification) {
        guard Preferences.homepodAppTriggerEnabled else { return }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier else { return }
        guard Preferences.homepodAppTriggerApps.contains(where: { $0.bundleID == bundleID }) else { return }
        guard !isCurrentTarget else { return }   // 已连上目标，不折腾
        let name = app.localizedName ?? bundleID
        Diag.log("解锁连HomePod：前台切到触发 App「\(name)」→ 切到目标输出")
        attemptSwitchWithRetry(reason: "App触发「\(name)」")
    }

    /// App 触发的切换：立即试一次，失败 2 秒后重试一次
    ///（AirPlay 可能刚上下线；连上即停，全部失败只写日志）。
    private func attemptSwitchWithRetry(reason: String) {
        cancelPending()
        for (index, delay) in [0.0, 2.0].enumerated() {
            let work = DispatchWorkItem { [weak self] in
                guard let self, Preferences.homepodAppTriggerEnabled else { return }
                guard !self.isCurrentTarget else { return }
                if self.connectNow() {
                    if index > 0 { Diag.log("解锁连HomePod：\(reason) 第 \(index + 1) 次尝试成功") }
                } else if index == [0.0, 2.0].count - 1 {
                    Diag.log("解锁连HomePod：\(reason) 两次尝试均未连上目标")
                }
            }
            pendingWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
}
