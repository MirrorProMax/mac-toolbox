import AppKit
import Foundation

/// 亮度 / 音量两条通道的统一运行时（放在 Core，供 #02-1 与 #02-2 共用）。
///
/// 模块只声明「我这条通道是否可用」：构建里包含该模块 + 用户开关打开，通道才生效。
/// 本服务据此决定：
/// - 按键监听接管哪些键（亮度 / 音量 / 静音）；只打包一个模块时不会抢另一个的键；
/// - 何时启停监听、何时同步显示器 DDC 档位；
/// - 音频输出变化时只停音量连发；HomePod 自动切回只属于音量通道。
final class MediaLevelService {
    static let shared = MediaLevelService()

    private var brightnessAvailable = false
    private var volumeAvailable = false
    private var started = false
    private var statusTimer: Timer?
    private var brightnessSteps = 0
    private var volumeSteps = 0

    /// 唤醒 / 解锁后的重建观察者（NSWorkspace + 分布式解锁通知）。
    private var resumeObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var resumeWorkItem: DispatchWorkItem?

    private init() {}

    // MARK: - 生命周期（由两个模块的 LifecycleSpec 调用，幂等且可叠加）

    /// 模块启动时登记自己存在于本次构建。两个模块都调用时取并集，避免互相覆盖。
    func start(brightnessAvailable: Bool, volumeAvailable: Bool) {
        self.brightnessAvailable = self.brightnessAvailable || brightnessAvailable
        self.volumeAvailable = self.volumeAvailable || volumeAvailable
        guard !started else { reconfigure(); return }
        started = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(reconfigure), name: .toolboxBrightnessDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(reconfigure), name: .toolboxVolumeDidChange, object: nil)
        LevelKeyEngine.brightness.onStep = { [weak self] _ in self?.noteStep(.brightness) }
        LevelKeyEngine.volume.onStep = { [weak self] _ in self?.noteStep(.volume) }
        observeSessionResume()
        reconfigure()
    }

    func stop() {
        resumeWorkItem?.cancel()
        resumeWorkItem = nil
        for (center, token) in resumeObservers { center.removeObserver(token) }
        resumeObservers.removeAll()
        AudioMonitor.shared.onStateChanged = nil
        AudioMonitor.shared.stop()
        KeyMonitor.shared.stop()
        HIDKeyMonitor.shared.stop()
        statusTimer?.invalidate()
        statusTimer = nil
        NotificationCenter.default.removeObserver(self)
        LevelKeyEngine.brightness.onStep = nil
        LevelKeyEngine.volume.onStep = nil
        brightnessSteps = 0
        volumeSteps = 0
        started = false
    }

    /// 用户切换任一通道开关后重算运行状态。
    @objc func reconfigure() {
        let brightnessOn = brightnessAvailable && Preferences.brightnessEnabled
        let volumeOn = volumeAvailable && Preferences.volumeEnabled

        // 音频输出变化 → 立即停音量连发，避免切走后仍继续写显示器 DDC。
        AudioMonitor.shared.onStateChanged = { [weak self] _ in
            guard let self, self.volumeOn else { return }
            LevelKeyEngine.volume.keyUp(1)
            LevelKeyEngine.volume.keyUp(-1)
        }
        // HomePod 自动切回只属于音量功能。
        if volumeOn {
            AudioMonitor.shared.start()
        } else {
            AudioMonitor.shared.stop()
        }

        // 按键监听按实际启用的通道接管键位。
        let channels = currentChannels()
        KeyMonitor.shared.enabledChannels = channels
        HIDKeyMonitor.shared.enabledChannels = channels

        if channels.isEmpty {
            KeyMonitor.shared.stop()
            HIDKeyMonitor.shared.stop()
            statusTimer?.invalidate()
            statusTimer = nil
            writeStatusFile()
            return
        }

        KeyMonitor.shared.start()
        HIDKeyMonitor.shared.start()
        for display in DDCController.shared.externalDisplays() {
            if brightnessOn { NativeLevel.brightness.syncFromDisplay(display) }
            if volumeOn { NativeLevel.volume.syncFromDisplay(display) }
        }
        if statusTimer == nil {
            statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.writeStatusFile()
            }
        }
        writeStatusFile()
    }

    // MARK: - 唤醒 / 解锁恢复

    private func currentChannels() -> Set<LevelChannel> {
        var channels: Set<LevelChannel> = []
        if brightnessOn { channels.insert(.brightness) }
        if volumeOn { channels.insert(.volume) }
        return channels
    }

    /// 锁屏 / 睡眠会拆掉 CGEventTap 的会话、关掉 IOHIDManager 的设备句柄，
    /// 并让 IOAVService 失效。三类通知都要覆盖：系统唤醒、屏幕唤醒、会话恢复、解锁。
    private func observeSessionResume() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in names {
            let token = workspaceCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                self?.scheduleResumeRebuild(reason: name.rawValue)
            }
            resumeObservers.append((workspaceCenter, token))
        }
        // 解锁通知由 loginwindow 发出，必须走 DistributedNotificationCenter。
        let distributed = DistributedNotificationCenter.default()
        let unlockToken = distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleResumeRebuild(reason: "com.apple.screenIsUnlocked")
        }
        resumeObservers.append((distributed, unlockToken))
    }

    /// 唤醒后 DDC 服务需要一点时间恢复应答；合并短时间内的多条通知，只重建一次。
    private func scheduleResumeRebuild(reason: String) {
        resumeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.started else { return }
            let channels = self.currentChannels()
            guard !channels.isEmpty else { return }
            Diag.log("媒体：\(reason) 后重建输入监听与 DDC 缓存")
            DDCController.shared.invalidate()
            self.restartInputs(channels: channels)
            for display in DDCController.shared.externalDisplays() {
                if channels.contains(.brightness) { NativeLevel.brightness.syncFromDisplay(display) }
                if channels.contains(.volume) { NativeLevel.volume.syncFromDisplay(display) }
            }
            self.writeStatusFile()
        }
        resumeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func restartInputs(channels: Set<LevelChannel>) {
        KeyMonitor.shared.enabledChannels = channels
        HIDKeyMonitor.shared.enabledChannels = channels
        KeyMonitor.shared.restart()
        HIDKeyMonitor.shared.restart()
    }

    // MARK: - 供菜单 / 设置调用

    var brightnessOn: Bool { brightnessAvailable && Preferences.brightnessEnabled }
    var volumeOn: Bool { volumeAvailable && Preferences.volumeEnabled }

    func targetDisplay() -> DisplayDevice? { DisplayResolver.target() }

    func noteStep(_ channel: LevelChannel) {
        // LevelKeyEngine 在私有队列上回调，而步数计数由主线程的 statusTimer 读取，
        // 切回主线程更新避免非原子读写竞争。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch channel {
            case .brightness: self.brightnessSteps += 1
            case .volume: self.volumeSteps += 1
            }
        }
    }

    @objc func brightnessUp() {
        guard let d = targetDisplay() else { return }
        _ = NativeLevel.brightness.step(1, on: d)
    }

    @objc func brightnessDown() {
        guard let d = targetDisplay() else { return }
        _ = NativeLevel.brightness.step(-1, on: d)
    }

    @objc func volumeUp() {
        guard let d = volumeDisplay() else { return }
        _ = NativeLevel.volume.step(1, on: d)
    }

    @objc func volumeDown() {
        guard let d = volumeDisplay() else { return }
        _ = NativeLevel.volume.step(-1, on: d)
    }

    @objc func toggleMute() {
        guard let d = volumeDisplay() else { return }
        NativeLevel.volume.toggleMute(on: d)
    }

    @objc func checkNow() {
        AudioMonitor.shared.scheduleCheck(reason: "手动", delay: 0)
    }

    /// 菜单动作：静默切回 HomePod，找不到目标时不弹窗（设置面板用带返回值的版本提示）。
    @objc func switchBackFromMenu() {
        _ = AudioMonitor.shared.switchToTargetManually()
    }

    func switchBack() -> Bool {
        AudioMonitor.shared.switchToTargetManually()
    }

    var audioStatusText: String { AudioMonitor.shared.statusText }
    var currentOutputName: String { DisplayAudioGate.currentOutput().name }

    /// 菜单里的亮度档位摘要，例如 `亮度 8/16`。
    func brightnessSummary() -> String {
        guard let d = targetDisplay() else { return "亮度 光标不在 DDC 显示器上" }
        return "亮度 \(NativeLevel.brightness.level(for: d))/16"
    }

    /// 菜单里的音量档位摘要，例如 `音量 6/16`。
    func volumeSummary() -> String {
        guard let d = volumeDisplay() else { return "音量 当前输出非显示器" }
        return "音量 \(NativeLevel.volume.level(for: d))/16"
    }

    private func volumeDisplay() -> DisplayDevice? {
        guard let d = targetDisplay(), DisplayAudioGate.isDisplayOutput(d) else { return nil }
        return d
    }

    private func writeStatusFile() {
        let target = targetDisplay()
        var lines: [String] = []
        lines.append("app=Mac 工具箱 / 亮度控制(#02-1) + 音量控制(#02-2)")
        lines.append("accessibility=\(KeyMonitor.shared.isAuthorized)")
        lines.append("eventTap=\(KeyMonitor.shared.isRunning)")
        lines.append("tapEnabled=\(KeyMonitor.shared.isTapEnabled)")
        lines.append("hidRunning=\(HIDKeyMonitor.shared.isRunning)")
        lines.append("brightnessEnabled=\(brightnessOn)")
        lines.append("volumeEnabled=\(volumeOn)")
        lines.append("targetDisplay=\(target.map { Int($0.id) } ?? -1)")
        lines.append("output=\(currentOutputName)")
        lines.append("steps=brightness:\(brightnessSteps) volume:\(volumeSteps)")
        try? lines.joined(separator: "\n").write(
            toFile: "/tmp/mactoolbox_media_status.txt", atomically: true, encoding: .utf8)
    }
}
