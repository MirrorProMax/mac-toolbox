import Foundation
import IOKit
import IOKit.hid

/// HID 亮度/音量键监听器（罗技 K380 等外接键盘）。
///
/// K380 的媒体键走 HID Consumer Control 页（0x0C）：
/// - 0x6F/0x70 = 亮度 +/-
/// - 0xE9/0xEA = 音量 +/-
/// - 0xE2 = 静音
/// 这类事件不产生 CGEvent，CGEventTap 收不到；必须直接读 IOHID。
/// 长按只在按下/松开各发一次事件，连发节奏由 LevelKeyEngine 负责。
final class HIDKeyMonitor {
    static let shared = HIDKeyMonitor()

    private var manager: IOHIDManager?
    private(set) var isRunning = false
    /// 本次构建 + 用户开关实际启用的通道；未启用的键一律放行给系统。
    var enabledChannels: Set<LevelChannel> = []

    /// 硬件按键的当前按下状态。K380 长按只发一次 down，系统不会替我们续期，
    /// 引擎看门狗通过这个状态判断「键还按着」，避免 1.5s 后连发中途停住。
    private let heldLock = NSLock()
    private var heldUsages: Set<UInt32> = []

    private init() {}

    deinit { stop() }

    func start() {
        guard !isRunning else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // 匹配所有设备，回调里再按 usage page 过滤。
        IOHIDManagerSetDeviceMatching(mgr, nil)

        IOHIDManagerRegisterInputValueCallback(
            mgr,
            { _, result, _, value in
                guard result == kIOReturnSuccess else { return }
                let elem = IOHIDValueGetElement(value)
                let page = IOHIDElementGetUsagePage(elem)
                let usage = IOHIDElementGetUsage(elem)
                guard page == 0x0C else { return }
                let v = IOHIDValueGetIntegerValue(value)
                // 先把 Consumer Control 页的二值按键全量留痕，再过滤白名单：
                // 不同键盘的亮度/音量键 usage 可能不同，只按白名单打日志无法发现新键位。
                if (0x60...0xEF).contains(usage) && (v == 0 || v == 1) {
                    DebugLog.line("HID RAW page=0x0C usage=0x\(String(format: "%02X", usage)) value=\(v)")
                }
                let isKey = [0x6F, 0x70, 0xE9, 0xEA, 0xE2].contains(usage)
                guard isKey else { return }
                HIDKeyMonitor.shared.handle(usage: usage, value: v)
            },
            nil
        )

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let opened = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else {
            NSLog("工具箱媒体: IOHIDManagerOpen 失败 (\(opened))")
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return
        }
        manager = mgr
        isRunning = true
    }

    func stop() {
        if let mgr = manager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        isRunning = false
        heldLock.lock(); heldUsages.removeAll(); heldLock.unlock()
    }

    /// 睡眠 / 锁屏后 IOHIDManager 的设备会话可能失效（回调不再触发）。
    /// 重建 = 关掉旧 manager 再重新匹配设备，唤醒/解锁后由 MediaLevelService 统一调用。
    func restart() {
        stop()
        start()
    }

    private func setHeld(_ usage: UInt32, _ held: Bool) {
        heldLock.lock()
        if held { heldUsages.insert(usage) } else { heldUsages.remove(usage) }
        heldLock.unlock()
    }

    private func isHeld(_ usage: UInt32) -> Bool {
        heldLock.lock()
        defer { heldLock.unlock() }
        return heldUsages.contains(usage)
    }

    private func handle(usage: UInt32, value: Int) {
        DebugLog.line("HID usage=0x\(String(format: "%02X", usage)) value=\(value)")
        let isBrightnessKey = [0x6F, 0x70].contains(usage)
        let channel: LevelChannel = isBrightnessKey ? .brightness : .volume
        guard enabledChannels.contains(channel) else {
            DebugLog.line("PASS disabled channel=\(channel.rawValue) usage=0x\(String(format: "%02X", usage))")
            return
        }

        if value == 1 {
            guard let display = DisplayResolver.target() else {
                // 光标不在 #02 管辖屏上：亮度键交给 macOS 原生处理（内建屏 / Sidecar /
                // Apple 外接屏都归系统）。这里必须留日志——否则「按了没反应」和
                // 「按了但改错了屏」在日志里长得一样，查不出来。
                if isBrightnessKey {
                    Diag.log("媒体键：亮度键放行（HID，光标不在 #02 管辖屏上）\(DisplayResolver.cursorDescription())")
                } else {
                    DebugLog.line("VOLUME PASS (no managed display under cursor) \(DisplayResolver.cursorDescription())")
                }
                return
            }
            // 把「硬件仍按住」的查询交给引擎：HID 长按没有系统连发 down 事件，
            // 引擎看门狗靠它续期，连发才能一路走到顶/到底而不是 1.5s 后卡住。
            let stillHeld: () -> Bool = { [weak self] in self?.isHeld(usage) ?? false }
            switch usage {
            case 0x6F, 0x70:
                setHeld(usage, true)
                LevelKeyEngine.brightness.keyDown(usage == 0x6F ? 1 : -1, on: display, holdCheck: stillHeld)
            case 0xE9, 0xEA, 0xE2:
                // 仅当默认音频输出就是这台显示器时才接管；否则放行给系统调真实输出设备。
                guard DisplayAudioGate.isDisplayOutput(display) else {
                    DebugLog.line("VOLUME PASS (audio output is not display)")
                    return
                }
                setHeld(usage, true)
                switch usage {
                case 0xE9, 0xEA:
                    LevelKeyEngine.volume.keyDown(usage == 0xE9 ? 1 : -1, on: display, holdCheck: stillHeld)
                default: NativeLevel.volume.toggleMute(on: display)
                }
            default: break
            }
        } else if value == 0 {
            setHeld(usage, false)
            switch usage {
            case 0x6F, 0x70: LevelKeyEngine.brightness.keyUp(usage == 0x6F ? 1 : -1)
            case 0xE9, 0xEA: LevelKeyEngine.volume.keyUp(usage == 0xE9 ? 1 : -1)
            default: break
            }
        }
    }
}
