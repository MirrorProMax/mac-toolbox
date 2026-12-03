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
                let isKey = [0x6F, 0x70, 0xE9, 0xEA, 0xE2].contains(usage)
                guard isKey else { return }
                let v = IOHIDValueGetIntegerValue(value)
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
    }

    /// 睡眠 / 锁屏后 IOHIDManager 的设备会话可能失效（回调不再触发）。
    /// 重建 = 关掉旧 manager 再重新匹配设备，唤醒/解锁后由 MediaLevelService 统一调用。
    func restart() {
        stop()
        start()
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
            guard let display = DisplayResolver.target() else { return }
            switch usage {
            case 0x6F: LevelKeyEngine.brightness.keyDown(1, on: display)
            case 0x70: LevelKeyEngine.brightness.keyDown(-1, on: display)
            case 0xE9, 0xEA, 0xE2:
                // 仅当默认音频输出就是这台显示器时才接管；否则放行给系统调真实输出设备。
                guard DisplayAudioGate.isDisplayOutput(display) else {
                    DebugLog.line("VOLUME PASS (audio output is not display)")
                    return
                }
                switch usage {
                case 0xE9: LevelKeyEngine.volume.keyDown(1, on: display)
                case 0xEA: LevelKeyEngine.volume.keyDown(-1, on: display)
                default: NativeLevel.volume.toggleMute(on: display)
                }
            default: break
            }
        } else if value == 0 {
            switch usage {
            case 0x6F, 0x70: LevelKeyEngine.brightness.keyUp(usage == 0x6F ? 1 : -1)
            case 0xE9, 0xEA: LevelKeyEngine.volume.keyUp(usage == 0xE9 ? 1 : -1)
            default: break
            }
        }
    }
}
