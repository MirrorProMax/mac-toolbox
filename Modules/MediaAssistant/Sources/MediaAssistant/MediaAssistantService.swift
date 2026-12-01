import AppKit
import Foundation

/// 媒体助手功能封装：复用原模块单例，不创建自己的菜单栏图标。
final class MediaAssistantService: NSObject {
    static let shared = MediaAssistantService()

    private var started = false
    private var statusTimer: Timer?
    private var brightnessSteps = 0
    private var volumeSteps = 0
    private let appVersion = "1.0"

    private override init() { super.init() }

    func start() {
        guard !started else { return }
        started = true

        AudioMonitor.shared.onStateChanged = { _ in
            // 输出设备变化时立即停止音量连发，避免切走后仍继续写显示器 DDC。
            LevelKeyEngine.volume.keyUp(1)
            LevelKeyEngine.volume.keyUp(-1)
        }
        AudioMonitor.shared.start()
        KeyMonitor.shared.start()

        LevelKeyEngine.brightness.onStep = { [weak self] _ in self?.brightnessSteps += 1 }
        LevelKeyEngine.volume.onStep = { [weak self] _ in self?.volumeSteps += 1 }
        HIDKeyMonitor.shared.start()

        for display in DDCController.shared.externalDisplays() {
            NativeLevel.brightness.syncFromDisplay(display)
            NativeLevel.volume.syncFromDisplay(display)
        }

        statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.writeStatusFile()
        }
        // 辅助功能授权弹窗统一由 ExitLockService 触发一次，避免启动时重复弹窗。
    }

    func stop() {
        AudioMonitor.shared.stop()
        KeyMonitor.shared.stop()
        HIDKeyMonitor.shared.stop()
        statusTimer?.invalidate()
        statusTimer = nil
        started = false
    }

    func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = [.info("媒体助手 v\(appVersion)")]

        if let target = DisplayResolver.target() {
            items.append(.info("目标显示器: \(DisplayResolver.name(for: target.id))（光标）"))
        }
        items.append(.info("当前输出: \(DisplayAudioGate.currentOutput().name)"))
        items.append(.info("HomePod 状态: \(AudioMonitor.shared.statusText)"))
        items.append(.separator())

        items.append(.action("立即检查", target: self, action: #selector(checkNow)))
        items.append(.action("立即切回 HomePod", target: self, action: #selector(switchBack)))
        items.append(.separator())
        items.append(.action("亮度 +1 档", target: self, action: #selector(brightnessUp)))
        items.append(.action("亮度 -1 档", target: self, action: #selector(brightnessDown)))
        items.append(.action("音量 +1 档", target: self, action: #selector(volumeUp)))
        items.append(.action("音量 -1 档", target: self, action: #selector(volumeDown)))
        items.append(.action("静音 / 恢复", target: self, action: #selector(toggleMute)))
        return items
    }

    private func volumeDisplay() -> DisplayDevice? {
        guard let d = DisplayResolver.target(), DisplayAudioGate.isDisplayOutput(d) else { return nil }
        return d
    }

    private func writeStatusFile() {
        let target = DisplayResolver.target()
        var lines: [String] = []
        lines.append("app=Mac 工具箱 / 媒体助手")
        lines.append("accessibility=\(KeyMonitor.shared.isAuthorized)")
        lines.append("eventTap=\(KeyMonitor.shared.isRunning)")
        lines.append("targetDisplay=\(target.map { Int($0.id) } ?? -1)")
        lines.append("output=\(DisplayAudioGate.currentOutput().name)")
        lines.append("steps=brightness:\(brightnessSteps) volume:\(volumeSteps)")
        try? lines.joined(separator: "\n").write(
            toFile: "/tmp/mactoolkit_media_status.txt", atomically: true, encoding: .utf8)
    }

    @objc func checkNow() {
        AudioMonitor.shared.scheduleCheck(reason: "手动", delay: 0)
    }

    @objc func switchBack() {
        if !AudioMonitor.shared.switchToTargetManually() {
            let alert = NSAlert()
            alert.messageText = "HomePod 当前不可用"
            alert.informativeText = "没有找到名称包含「HomePod」的音频输出设备。"
            alert.addButton(withTitle: "知道了")
            alert.runModal()
        }
    }

    @objc func brightnessUp() {
        if let d = DisplayResolver.target() { _ = NativeLevel.brightness.step(1, on: d) }
    }

    @objc func brightnessDown() {
        if let d = DisplayResolver.target() { _ = NativeLevel.brightness.step(-1, on: d) }
    }

    @objc func volumeUp() {
        if let d = volumeDisplay() { _ = NativeLevel.volume.step(1, on: d) }
    }

    @objc func volumeDown() {
        if let d = volumeDisplay() { _ = NativeLevel.volume.step(-1, on: d) }
    }

    @objc func toggleMute() {
        if let d = volumeDisplay() { NativeLevel.volume.toggleMute(on: d) }
    }
}
