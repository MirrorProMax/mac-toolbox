import Foundation
import IOKit
import IOKit.hid
import AppKit
import CoreGraphics

/// #06 推出键自定义：外接键盘（罗技 K380 等）的「推出 / Eject」键可配两种动作。
///
/// 推出键在 HID Consumer Control 页（0x0C）的 usage 是 0xB8。它与亮度/音量媒体键
/// 一样不产生 CGEvent，CGEventTap 收不到，必须直接读 IOHID（见 Core/HIDKeyMonitor 注释）。
/// 本模块自带独立 IOHIDManager，不依赖 MediaLevelService，单独打包 `--modules 06` 也能用。
///
/// 两种动作互斥，由 Preferences.ejectActionMode 决定：
/// - 长按锁屏（默认）：按住达到阈值（默认 500ms）锁一次，短按松手什么都不做。
/// - 单击切换 Siri：短按松手切换 Siri 面板（显示则关、隐藏则开），按住达到阈值什么都不做。
/// 定时器只判定「短按还是长按」，回调置 fired 标记；具体动作在定时器或松手时执行。
/// 回调都在主线程 run loop 上，无需切回。
final class EjectKeyLock {
    static let shared = EjectKeyLock()

    private var manager: IOHIDManager?
    private(set) var isRunning = false

    /// 本轮按键是否已达时长阈值（长按已判定）：防止重复触发，也让松手时不误判成单击。
    private var fired = false
    /// 当前是否处于「按下待判定」状态；用于忽略重复上报的 value==1。
    private var armed = false
    /// 短按 / 长按判定计时器（主线程）。
    private var timer: DispatchSourceTimer?

    private init() {}

    deinit { stop() }

    // MARK: - 生命周期

    /// 由 #06 的 lifecycleSpec.start 调用：注册开关通知并按当前偏好决定是否启动监听。
    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(onEnabledChanged),
            name: .toolboxEjectLockDidChange, object: nil
        )
        applyState()
    }

    /// 由 #06 的 lifecycleSpec.stop 调用：停止监听并移除观察者。
    func stop() {
        NotificationCenter.default.removeObserver(self)
        stopMonitor()
    }

    @objc private func onEnabledChanged() {
        applyState()
    }

    private func applyState() {
        if Preferences.ejectLockEnabled {
            startMonitor()
        } else {
            stopMonitor()
        }
    }

    // MARK: - HID 监听

    private func startMonitor() {
        guard !isRunning else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // 匹配所有设备，回调里再按 usage page / usage 过滤（与 Core/HIDKeyMonitor 一致）。
        IOHIDManagerSetDeviceMatching(mgr, nil)

        IOHIDManagerRegisterInputValueCallback(
            mgr,
            { _, result, _, value in
                guard result == kIOReturnSuccess else { return }
                let elem = IOHIDValueGetElement(value)
                // Consumer Control 页的推出键。
                guard IOHIDElementGetUsagePage(elem) == 0x0C,
                      IOHIDElementGetUsage(elem) == 0xB8 else { return }
                let v = IOHIDValueGetIntegerValue(value)
                EjectKeyLock.shared.handle(pressed: v == 1)
            },
            nil
        )

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else {
            NSLog("工具箱 #06: IOHIDManagerOpen 失败 (\(opened))")
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return
        }
        manager = mgr
        isRunning = true
        NSLog("工具箱 #06: 推出键监听已启动")
    }

    private func stopMonitor() {
        cancelTimer()
        armed = false
        fired = false
        if let mgr = manager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        isRunning = false
    }

    /// 收到推出键按下/松开。回调在 IOHIDManager 所在的主线程 run loop 上。
    private func handle(pressed: Bool) {
        if pressed {
            // 忽略长按期间重复上报的按下事件；按住不放只判定一次。
            guard !armed else { return }
            armed = true
            fired = false
            scheduleDeadline(afterMs: Preferences.ejectLockHoldMs)
        } else {
            // 重复上报的松开要挡掉，否则单击模式下会切换两次 Siri。
            guard armed else { return }
            armed = false
            cancelTimer()
            let isShortPress = !fired
            fired = false
            if isShortPress && Preferences.ejectActionMode == Preferences.ejectActionLaunchApp {
                EjectKeyLock.toggleSiri()
            }
        }
    }

    private func scheduleDeadline(afterMs ms: Int) {
        cancelTimer()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(ms))
        t.setEventHandler { [weak self] in
            guard let self, self.armed, !self.fired else { return }
            self.fired = true
            // 单击打开 App 的模式下，长按已到阈值就什么都不做；fired 会让松手不误触发。
            guard Preferences.ejectActionMode == Preferences.ejectActionLock else { return }
            let ok = EjectKeyLock.lockScreen()
            NSLog("工具箱 #06: 推出键长按达 \(ms)ms，锁屏调用结果=\(ok)")
            // 锁屏会话切换可能导致松手事件（value==0）丢失，armed 卡在 true 会让
            // 之后所有按下被 `guard !armed` 吞掉、功能永久失效。延迟复位兜底：
            // 正常路径松手早已复位，此处只处理事件丢失的残局。
            // 只在锁屏模式兜底：App 模式不锁屏，松手事件不会丢，多兜一个反而会让
            // 按住不放的用户在中途被重置，重复上报的按下可能重新判定成单击。
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.fired else { return }
                self.fired = false
                self.armed = false
                self.cancelTimer()
            }
        }
        t.resume()
        timer = t
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - 切换 Siri

    /// 单击模式下切换 Siri 面板：显示则关掉，隐藏则唤起。
    ///
    /// Siri 的进程（com.apple.Siri / SiriNCService）常驻，不能用 runningApplications 判断
    /// 面板是否显示；`open Siri.app` 本身也不是可靠的 toggle（快速连按会因动画时序错乱）。
    /// 实测可靠依据：面板显示时 SiriNCService 在 CGWindowList 里有 alpha>0.5、
    /// 宽高都 >300 的窗口；隐藏时只有 alpha=0 的隐藏窗口。
    /// 关用 Esc（实测可关闭面板），开用 open（实测可唤起），两条路各自独立不依赖时序。
    static func toggleSiri() {
        if siriPanelVisible() {
            dismissSiri()
        } else {
            presentSiri()
        }
    }

    /// Siri 面板当前是否显示。
    private static func siriPanelVisible() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for window in list {
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            guard owner == "SiriNCService" else { continue }
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 0
            guard alpha > 0.5 else { continue }
            let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let width = bounds["Width"] as? Int ?? 0
            let height = bounds["Height"] as? Int ?? 0
            if width > 300 && height > 300 { return true }
        }
        return false
    }

    /// 唤起 Siri 面板。
    private static func presentSiri() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Siri.app"))
    }

    /// 关掉 Siri 面板：合成 Esc 键。这是系统关闭 Siri 面板的标准方式。
    private static func dismissSiri() {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)?.post(tap: .cghidEventTap) // Esc
        CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)?.post(tap: .cghidEventTap)
    }

    // MARK: - 锁屏执行

    /// 调用系统锁屏。
    /// - 首选：login.framework 的 `SACLockScreenImmediate`（私有 API，动态查找，符号缺失则回退）。
    /// - 回退：合成 ⌘⌃Q（macOS 默认锁屏快捷键；需辅助功能且系统未禁用该快捷键）。
    /// - Returns: 首选路径是否成功发起；回退路径返回 false 但仍有动作。
    @discardableResult
    static func lockScreen() -> Bool {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login",
                               RTLD_LAZY) {
            defer { dlclose(handle) }
            if let sym = dlsym(handle, "SACLockScreenImmediate") {
                typealias LockFn = @convention(c) () -> Void
                let fn = unsafeBitCast(sym, to: LockFn.self)
                fn()
                return true
            }
        }
        // 回退：⌘⌃Q 锁屏快捷键。通过 CGEvent 合成需要辅助功能权限。
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 12, keyDown: true) // Q
        down?.flags = [.maskCommand, .maskControl]
        let up = CGEvent(keyboardEventSource: src, virtualKey: 12, keyDown: false)
        up?.flags = [.maskCommand, .maskControl]
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        return false
    }
}
