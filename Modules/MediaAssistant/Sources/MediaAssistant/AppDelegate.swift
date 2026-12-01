import Foundation
import AppKit
import CoreGraphics

/// 媒体助手主控制器：菜单栏单图标 + 组合各模块。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var outputMenuItem: NSMenuItem?
    private var statusMenuItem: NSMenuItem?
    private var displayMenuItem: NSMenuItem?
    private var brightnessSteps = 0
    private var volumeSteps = 0

    private let appName = "媒体助手"
    private let version = "1.0.0"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // accessory 模式：无 Dock 图标，仅菜单栏

        buildMenu()
        // 输出设备变化时立即停止音量连发，避免切走后仍继续写显示器 DDC
        AudioMonitor.shared.onStateChanged = { [weak self] _ in
            LevelKeyEngine.volume.keyUp(1)
            LevelKeyEngine.volume.keyUp(-1)
            self?.refreshMenu()
        }
        AudioMonitor.shared.start()
        KeyMonitor.shared.start()

        // 亮度/音量共用 16 档 + 原生连发引擎；K380 HID 与 Apple 媒体键共用。
        LevelKeyEngine.brightness.onStep = { [weak self] _ in self?.brightnessSteps += 1 }
        LevelKeyEngine.volume.onStep = { [weak self] _ in self?.volumeSteps += 1 }
        HIDKeyMonitor.shared.start()

        // 启动时按各显示器实际 DDC 值校准亮度/音量档位
        for display in DDCController.shared.externalDisplays() {
            NativeLevel.brightness.syncFromDisplay(display)
            NativeLevel.volume.syncFromDisplay(display)
        }

        refreshMenu()

        // 排障状态文件（3 秒后写，之后每 2 秒刷新）
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.writeStatusFile() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.writeStatusFile() }

        if !KeyMonitor.shared.isAuthorized {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let alert = NSAlert()
                alert.messageText = "需要辅助功能权限"
                alert.informativeText = "亮度/音量键控制需要辅助功能授权。请到 系统设置 → 隐私与安全性 → 辅助功能 中勾选「媒体助手」，然后重新打开本应用。"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "知道了")
                alert.runModal()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioMonitor.shared.stop()
        KeyMonitor.shared.stop()
        HIDKeyMonitor.shared.stop()
    }

    // MARK: - 菜单栏

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // sparkles = 智能辅助/自动优化语义，与具体亮度功能解耦，表达「助手」身份
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        if let icon = NSImage(systemSymbolName: "sparkles", accessibilityDescription: appName) {
            statusItem?.button?.image = icon.withSymbolConfiguration(config)
            statusItem?.button?.image?.isTemplate = true
        } else {
            statusItem?.button?.title = appName
        }
        statusItem?.menu = menu

        let titleItem = NSMenuItem(title: "\(appName) v\(version)", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let display = NSMenuItem(title: "目标显示器: —", action: nil, keyEquivalent: "")
        display.isEnabled = false
        displayMenuItem = display
        menu.addItem(display)

        let output = NSMenuItem(title: "当前输出: —", action: nil, keyEquivalent: "")
        output.isEnabled = false
        outputMenuItem = output
        menu.addItem(output)

        let status = NSMenuItem(title: "HomePod状态: —", action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusMenuItem = status
        menu.addItem(status)

        menu.addItem(.separator())

        let check = NSMenuItem(title: "立即检查", action: #selector(checkNow), keyEquivalent: "")
        check.target = self
        menu.addItem(check)

        let switchBack = NSMenuItem(title: "立即切回HomePod", action: #selector(switchBack), keyEquivalent: "")
        switchBack.target = self
        menu.addItem(switchBack)

        menu.addItem(.separator())

        for item in [
            NSMenuItem(title: "亮度 +1 档", action: #selector(brightnessUp), keyEquivalent: ""),
            NSMenuItem(title: "亮度 -1 档", action: #selector(brightnessDown), keyEquivalent: ""),
            NSMenuItem(title: "音量 +1 档", action: #selector(volumeUp), keyEquivalent: ""),
            NSMenuItem(title: "音量 -1 档", action: #selector(volumeDown), keyEquivalent: ""),
            NSMenuItem(title: "静音 / 恢复", action: #selector(toggleMute), keyEquivalent: "")
        ] {
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func writeStatusFile() {
        let target = DisplayResolver.target()
        let cursor = DisplayResolver.cursorDisplayID().map { Int($0) } ?? -1
        var lines: [String] = []
        lines.append("app=媒体助手 v\(version) (Swift)")
        lines.append("menu=\(statusItem != nil)")
        lines.append("accessibility=\(KeyMonitor.shared.isAuthorized)")
        lines.append("eventTap=\(KeyMonitor.shared.isRunning)")
        lines.append("intercepted=\(KeyMonitor.shared.interceptedCount)")
        lines.append("hidKeys=\(HIDKeyMonitor.shared.keyEventCount) lastUsage=0x\(String(format: "%02X", HIDKeyMonitor.shared.lastUsage))")
        lines.append("hidRunning=\(HIDKeyMonitor.shared.isRunning)")
        lines.append("cursorDisplay=\(cursor)")
        lines.append("targetDisplay=\(target.map { Int($0.id) } ?? -1)")
        lines.append("brightness=\(NativeLevel.brightness.summary(for: target))")
        lines.append("volume=\(NativeLevel.volume.summary(for: target))")
        lines.append("steps=brightness:\(brightnessSteps) volume:\(volumeSteps)")
        let audioOutput = DisplayAudioGate.currentOutput()
        lines.append("output=\(audioOutput.name)")
        lines.append("outputUID=\(audioOutput.uid)")
        lines.append("volumeGate=\(target.map { DisplayAudioGate.isDisplayOutput($0) } ?? false)")
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(toFile: "/tmp/media_assistant_swift_status.txt", atomically: true, encoding: .utf8)
        refreshMenu()
    }

    private func refreshMenu() {
        if let target = DisplayResolver.target() {
            let name = DisplayResolver.name(for: target.id)
            displayMenuItem?.title = "目标显示器: \(name) (光标)"
        } else {
            displayMenuItem?.title = "目标显示器: 无可用 DDC"
        }
        let audioOutput = DisplayAudioGate.currentOutput()
        if let target = DisplayResolver.target(), DisplayAudioGate.isDisplayOutput(target) {
            outputMenuItem?.title = "当前输出: \(audioOutput.name)（显示器音量已接管）"
        } else {
            outputMenuItem?.title = "当前输出: \(audioOutput.name)（音量键交给系统）"
        }
        statusMenuItem?.title = "HomePod状态: " + AudioMonitor.shared.statusText
    }

    // MARK: - 菜单动作

    @objc private func checkNow() {
        AudioMonitor.shared.scheduleCheck(reason: "手动", delay: 0)
        refreshMenu()
    }

    @objc private func switchBack() {
        if !AudioMonitor.shared.switchToTargetManually() {
            let alert = NSAlert()
            alert.messageText = "HomePod当前不可用"
            alert.informativeText = "没有找到名称包含「HomePod」的音频输出设备。"
            alert.alertStyle = .informational
            alert.runModal()
        }
    }

    @objc private func brightnessUp() {
        if let d = DisplayResolver.target() { _ = NativeLevel.brightness.step(1, on: d) }
    }

    @objc private func brightnessDown() {
        if let d = DisplayResolver.target() { _ = NativeLevel.brightness.step(-1, on: d) }
    }

    /// 菜单音量操作同样遵守闸门：音频输出不是显示器时不改显示器 DDC。
    private func volumeDisplay() -> DisplayDevice? {
        guard let d = DisplayResolver.target(), DisplayAudioGate.isDisplayOutput(d) else { return nil }
        return d
    }

    @objc private func volumeUp() {
        if let d = volumeDisplay() { _ = NativeLevel.volume.step(1, on: d) }
    }

    @objc private func volumeDown() {
        if let d = volumeDisplay() { _ = NativeLevel.volume.step(-1, on: d) }
    }

    @objc private func toggleMute() {
        if let d = volumeDisplay() { NativeLevel.volume.toggleMute(on: d) }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }
}
