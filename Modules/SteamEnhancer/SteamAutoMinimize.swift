import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// #09-1：Steam 主界面失焦时自动最小化（台前调度下即「缩到左边」）。
///
/// 为什么需要单独做：
/// - Steam 主界面窗口实际属于 accessory 进程 `com.valvesoftware.steam.helper`
///   （不是 `com.valvesoftware.Steam` 主进程），且标题为 "Steam"、子角色 AXStandardWindow。
/// - 该窗口的 AX 树没有子按钮、不支持 AXMinimize 动作，写入 `AXMinimized` 也静默无效；
///   `NSRunningApplication.hide()` 对 accessory 进程返回 false。
/// - 因此先尝试公开 AX 最小化（兼容未来版本 / 标准 Cocoa 窗口），无效时临时激活 Steam
///   投递 ⌘M 触发它自己的「最小化」，再立刻恢复原先的前台 App。
///
/// 权限红线：未获辅助功能授权时完全不碰 AX API，只做 ≤1s 的授权状态探测。
final class SteamAutoMinimize {
    static let shared = SteamAutoMinimize()

    private static let tickInterval: TimeInterval = 0.4
    /// 失焦持续多久才判定为「用户已切走」，避免瞬时焦点抖动误触发。
    private static let unfocusedGrace: TimeInterval = 0.6
    /// 两次最小化之间的冷却，防止恢复窗口时反复触发。
    private static let cooldown: TimeInterval = 2.0
    /// 主窗口最小面积阈值（pt²），排除 Steam 的各类小弹窗 / 通知窗。
    private static let mainWindowMinArea: CGFloat = 400_000

    private var timer: Timer?
    private var enabled = false
    private var unfocusedSince: Date?
    private var lastMinimizeAt = Date.distantPast
    private var minimizing = false

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification, object: nil)
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            start()
        } else {
            stop()
            unfocusedSince = nil
        }
    }

    private func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func defaultsChanged() {
        let on = SteamPreferences.autoMinimizeEnabled
        if on != enabled { setEnabled(on) }
    }

    private func tick() {
        guard enabled, !minimizing else { return }
        // 权限红线：未授权时只探测状态，绝不调用任何 AXUIElement*。
        guard AXIsProcessTrusted() else { return }

        guard let (steamApp, window, frame) = findMainWindow() else {
            unfocusedSince = nil
            return
        }
        if isFocused(window, frame: frame, pid: steamApp.processIdentifier) {
            unfocusedSince = nil
            return
        }
        let now = Date()
        if unfocusedSince == nil {
            unfocusedSince = now
            return
        }
        guard now.timeIntervalSince(unfocusedSince!) >= Self.unfocusedGrace,
              now.timeIntervalSince(lastMinimizeAt) >= Self.cooldown else { return }
        unfocusedSince = nil
        lastMinimizeAt = now
        minimize(steamApp: steamApp, window: window)
    }

    /// 在 Steam 主 / Helper 进程中找面积最大的可见标准窗口作为主界面。
    private func findMainWindow() -> (NSRunningApplication, AXUIElement, CGRect)? {
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier?.lowercased() else { return false }
            return id == "com.valvesoftware.steam" || id == "com.valvesoftware.steam.helper"
        }
        var best: (NSRunningApplication, AXUIElement, CGRect, CGFloat)?
        for app in apps {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
                  let windows = ref as? [AXUIElement] else { continue }
            for window in windows {
                var roleRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &roleRef) == .success,
                      (roleRef as? String) == "AXWindow" else { continue }
                var miniRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &miniRef) == .success,
                   (miniRef as? Bool) == true { continue }
                guard let frame = WindowManager.getFrame(window) else { continue }
                let area = frame.width * frame.height
                guard area >= Self.mainWindowMinArea else { continue }
                if let current = best, current.3 >= area { continue }
                best = (app, window, frame, area)
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    /// 焦点窗口是否就是 Steam 主窗口（按 pid + 帧近似判定，避免 AXUIElement 引用不等）。
    private func isFocused(_ window: AXUIElement, frame: CGRect, pid: pid_t) -> Bool {
        guard let focused = WindowManager.focusedWindow(),
              let focusedFrame = WindowManager.getFrame(focused) else { return false }
        var focusedPid: pid_t = 0
        guard AXUIElementGetPid(focused, &focusedPid) == .success,
              focusedPid == pid else { return false }
        return abs(focusedFrame.origin.x - frame.origin.x) <= 4
            && abs(focusedFrame.origin.y - frame.origin.y) <= 4
            && abs(focusedFrame.width - frame.width) <= 4
            && abs(focusedFrame.height - frame.height) <= 4
    }

    private func minimize(steamApp: NSRunningApplication, window: AXUIElement) {
        minimizing = true
        // 先试公开 AX（无焦点闪烁）；对 Steam 这类 CEF 窗口会静默失败，随后走 ⌘M。
        if AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success {
            var check: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &check) == .success,
               (check as? Bool) == true {
                minimizing = false
                return
            }
        }
        let previous = NSWorkspace.shared.frontmostApplication
        steamApp.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            let down = CGEvent(keyboardEventSource: nil, virtualKey: 0x0D, keyDown: true)!
            down.flags = .maskCommand
            let up = CGEvent(keyboardEventSource: nil, virtualKey: 0x0D, keyDown: false)!
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                previous?.activate(options: [])
                self?.minimizing = false
            }
        }
    }
}
