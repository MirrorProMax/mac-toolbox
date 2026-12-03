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
    private var pendingWork: [DispatchWorkItem] = []

    // MARK: - 生命周期（#07 lifecycleSpec 调用）

    func start() {
        installObservers()
        Diag.log("解锁连HomePod：监听已启动（解锁/唤醒后自动切到 HomePod）")
    }

    func stop() {
        cancelPending()
        removeObservers()
        Diag.log("解锁连HomePod：监听已停止")
    }

    // MARK: - 状态

    /// 当前默认输出设备名（用于菜单 / 设置展示）。
    var currentOutputName: String {
        DisplayAudioGate.currentOutput().name
    }

    /// 当前默认输出是否已是 HomePod（包含匹配，覆盖「客厅的HomePod」等命名）。
    var isCurrentTarget: Bool {
        currentOutputName.contains("HomePod")
    }

    /// 立即连上 HomePod。找不到设备返回 false（不视为错误，可能是 AirPlay 还没上线）。
    @discardableResult
    func connectNow() -> Bool {
        guard AudioMonitor.shared.switchToTargetManually() else {
            Diag.log("解锁连HomePod：未找到 HomePod 设备（CoreAudio 设备列表无匹配）")
            return false
        }
        Diag.log("解锁连HomePod：默认输出已切到 HomePod")
        return true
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
}
