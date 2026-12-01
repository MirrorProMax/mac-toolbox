import Foundation
import IOKit
import IOKit.hid
import AppKit

/// #08 推出键锁屏：长按外接键盘（罗技 K380 等）的「推出 / Eject」键触发锁屏。
///
/// 推出键在 HID Consumer Control 页（0x0C）的 usage 是 0xB8。它与亮度/音量媒体键
/// 一样不产生 CGEvent，CGEventTap 收不到，必须直接读 IOHID（见 Core/HIDKeyMonitor 注释）。
/// 本模块自带独立 IOHIDManager，不依赖 MediaLevelService，单独打包 `--modules 08` 也能用。
///
/// 时序：按下（value==1）记录按下时刻并启动一次性定时器；松开（value==0）取消。
/// 到达设定时长（默认 1000ms）触发一次锁屏，按住不放不会重复触发；松手后重置。
/// 定时器回调放在主线程执行，锁屏 API 调用在主线程完成（无需切回）。
final class EjectKeyLock {
    static let shared = EjectKeyLock()

    private var manager: IOHIDManager?
    private(set) var isRunning = false

    /// 本轮按键是否已触发过锁屏，长按期间防止重复。
    private var fired = false
    /// 当前是否处于「按下待判定」状态；用于忽略重复上报的 value==1。
    private var armed = false
    /// 长按计时器（主线程）。
    private var timer: DispatchSourceTimer?

    /// 锁屏执行方式（供菜单/诊断展示）。
    private(set) var lockMethod = "未初始化"

    private init() {}

    deinit { stop() }

    // MARK: - 生命周期

    /// 由 #08 的 lifecycleSpec.start 调用：注册开关通知并按当前偏好决定是否启动监听。
    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(onEnabledChanged),
            name: .toolboxEjectLockDidChange, object: nil
        )
        applyState()
        resolveLockMethod()
    }

    /// 由 #08 的 lifecycleSpec.stop 调用：停止监听并移除观察者。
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
            NSLog("工具箱 #08: IOHIDManagerOpen 失败 (\(opened))")
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return
        }
        manager = mgr
        isRunning = true
        NSLog("工具箱 #08: 推出键监听已启动")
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
            scheduleLock(afterMs: Preferences.ejectLockHoldMs)
        } else {
            // 松开：取消未到时的计时；已经触发过则只重置状态，不重复锁屏。
            armed = false
            cancelTimer()
        }
    }

    private func scheduleLock(afterMs ms: Int) {
        cancelTimer()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(ms))
        t.setEventHandler { [weak self] in
            guard let self, self.armed, !self.fired else { return }
            self.fired = true
            let ok = EjectKeyLock.lockScreen()
            NSLog("工具箱 #08: 推出键长按达 \(ms)ms，锁屏调用结果=\(ok)")
        }
        t.resume()
        timer = t
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - 锁屏执行

    /// 探测锁屏方式，供设置面板显示。
    private func resolveLockMethod() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login",
                               RTLD_LAZY) {
            defer { dlclose(handle) }
            if dlsym(handle, "SACLockScreenImmediate") != nil {
                lockMethod = "系统锁屏 API（login.framework）"
                return
            }
        }
        lockMethod = "⌘⌃Q 快捷键回退（需辅助功能 + 系统开启该快捷键）"
    }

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
