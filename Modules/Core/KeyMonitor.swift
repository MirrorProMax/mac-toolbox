import Foundation
import CoreGraphics
import AppKit

/// 亮度/音量键监听器：Apple 键盘 F1/F2、音量键与蓝牙键盘 keycode 144/145、160/161/158。
/// 统一交给 LevelKeyEngine，和 K380 HID 键共享同一套步进 + 连发手感。
final class KeyMonitor {
    static let shared = KeyMonitor()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    var isRunning = false

    /// 本次构建 + 用户开关实际启用的通道。空集合时不启动；未启用的键一律放行给系统。
    var enabledChannels: Set<LevelChannel> = []

    /// NX_SYSDEFINED = 14（Apple 键盘媒体键事件），CGEventType 未暴露命名常量。
    private let systemDefinedType = CGEventType(rawValue: 14)!
    /// 原始事件留痕去重（同一 data 1 秒内只记一次），避免 data=0 的系统事件刷爆日志。
    private var lastSysDefData: Int64 = -1
    private var lastSysDefLogAt = Date.distantPast

    private init() {}

    deinit { stop() }

    func start() {
        guard !isRunning else { return }
        let mask: CGEventMask = (1 << systemDefinedType.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: { _, type, event, _ in
                                              KeyMonitor.shared.handle(type: type, event: event)
                                          },
                                          userInfo: nil) else {
            NSLog("工具箱媒体: CGEventTap 建立失败（辅助功能未授权？）")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = runLoopSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    func stop() {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    /// 睡眠 / 锁屏后 CGEventTap 可能被系统静默失效（`isRunning` 仍是 true，但 tap 不再收事件）。
    /// 重建 = 停掉旧 tap 再新建，唤醒/解锁后由 MediaLevelService 统一调用。
    func restart() {
        stop()
        start()
    }

    /// 给状态文件用：区分「已启动」与「tap 实际仍启用」。
    var isTapEnabled: Bool {
        guard let tap = eventTap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    var isAuthorized: Bool { AXIsProcessTrusted() }

    /// 处理自定义外接屏调节组合键，返回 true 表示已吞掉事件。
    /// 目标屏优先取光标所在管辖屏；光标不在管辖屏时回退到第一台外接屏——
    /// 主动按下这组专用键即明确表达「要调外接屏」，无需先把鼠标挪过去。
    private func consumesCustomLevelShortcut(type: CGEventType, event: CGEvent) -> Bool {
        let flags = event.flags
        guard flags.contains(.maskControl), flags.contains(.maskAlternate),
              !flags.contains(.maskCommand), !flags.contains(.maskShift) else { return false }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let channel: LevelChannel
        let direction: Int
        switch code {
        case 126: channel = .brightness; direction = 1     // ⌃⌥↑
        case 125: channel = .brightness; direction = -1    // ⌃⌥↓
        case 123: channel = .volume;     direction = 1     // ⌃⌥←
        case 124: channel = .volume;     direction = -1    // ⌃⌥→
        default: return false
        }
        guard enabledChannels.contains(channel) else { return false }
        guard let display = DisplayResolver.target() ?? DDCController.shared.externalDisplays().first else {
            Diag.log("自定义快捷键：无可用外接屏，放行")
            return false
        }
        let engine = channel == .brightness ? LevelKeyEngine.brightness : .volume
        if type == .keyDown {
            Diag.log("自定义快捷键：\(channel.rawValue) \(direction > 0 ? "+" : "-") display=\(display.id)")
            engine.keyDown(direction, on: display)
        } else {
            engine.keyUp(direction)
        }
        return true
    }

    // MARK: - 事件处理

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return nil
        }

        var keycode: Int64 = -1
        var isDown = true

        if type == systemDefinedType {
            let data = event.getIntegerValueField(.eventSourceUserData)
            keycode = (data >> 16) & 0xFF
            // NX_SYSDEFINED 的按键状态字节在不同 macOS / 键盘布局下可能落在最低字节
            // (data & 0xFF) 或次低字节 ((data >> 8) & 0xFF)。两种都认，只认明确的
            // down(0x0A) / up(0x0B)，避免解析失败后静默放行给系统（表现为调内建屏亮度）。
            let low = data & 0xFF
            let mid = (data >> 8) & 0xFF
            let keyState = (low == 0x0A || low == 0x0B) ? low : mid
            isDown = keyState == 0x0A
            // 记录所有 NX_SYSDEFINED（含 data=0）：macOS 27.3 上 Apple 内建键盘亮度键的
            // 实际事件形态尚未确认，只按白名单或 data != 0 过滤会再次造成静默放行盲区。
            let now = Date()
            if data != lastSysDefData || now.timeIntervalSince(lastSysDefLogAt) > 1.0 {
                Diag.log("媒体键 NX_SYSDEFINED: data=0x\(String(data, radix: 16)) keycode=\(keycode) keyState=0x\(String(keyState, radix: 16))")
                lastSysDefData = data
                lastSysDefLogAt = now
            }
            guard keyState == 0x0A || keyState == 0x0B else { return Unmanaged.passRetained(event) }
        } else if type == .keyDown || type == .keyUp {
            // macOS 27.3 起 Apple 内建键盘 F1/F2 亮度键在 HID/WindowServer 层被直接消费，
            // CGEventTap、IOHIDManager、hidutil 重映射均拦不到（合成事件能抓到，真实按键抓不到）。
            // 因此提供一组专用组合键兜底，复用同一套 LevelKeyEngine / OSD：
            //   ⌃⌥↑ / ⌃⌥↓ = 外接屏亮度 +/-；⌃⌥← / ⌃⌥→ = 外接屏音量 +/-
            if consumesCustomLevelShortcut(type: type, event: event) { return nil }
            keycode = event.getIntegerValueField(.keyboardEventKeycode)
            isDown = type == .keyDown
        } else {
            return Unmanaged.passRetained(event)
        }

        // 144/145 = 亮度 +/-；160/161 = 音量 +/-；158 = 静音
        let brightnessUp = keycode == 144
        let brightnessDown = keycode == 145
        let volumeUp = keycode == 160
        let volumeDown = keycode == 161
        let mute = keycode == 158
        guard brightnessUp || brightnessDown || volumeUp || volumeDown || mute else {
            return Unmanaged.passRetained(event)
        }

        let isBrightness = brightnessUp || brightnessDown
        // 通道未启用（未打包该模块，或用户关掉）→ 放行给系统，不抢别的功能的键。
        let channel: LevelChannel = isBrightness ? .brightness : .volume
        guard enabledChannels.contains(channel) else {
            Diag.log("媒体键：\(keycode) 收到但通道未启用 \(channel)")
            return Unmanaged.passRetained(event)
        }
        // 音量键只在「光标位于支持 DDC 的显示器」且「默认音频输出就是该显示器」时才接管；
        // 否则放行给系统，让系统调整 HomePod / AirPods / 扬声器等真实输出设备。
        if !isBrightness {
            guard let display = DisplayResolver.target(),
                  DisplayAudioGate.isDisplayOutput(display) else {
                return Unmanaged.passRetained(event)
            }
        }

        let direction: Int = (brightnessUp || volumeUp) ? 1 : -1

        if mute {
            if isDown, let display = DisplayResolver.target() {
                NativeLevel.volume.toggleMute(on: display)
            }
        } else if isBrightness {
            let engine = LevelKeyEngine.brightness
            // 光标不在归 #02 管的屏上（iPad / 内建屏 / Apple 外接屏 / 桥接期）→ 整条链路放行给
            // 系统：macOS 原生接管这些屏的亮度（光标在哪系统调哪），本机不再吞键。
            guard let target = DisplayResolver.target() else {
                if isDown {
                    Diag.log("媒体键：亮度键放行（光标不在 #02 管辖屏上）\(DisplayResolver.cursorDescription())")
                }
                return Unmanaged.passRetained(event)
            }
            if isDown {
                engine.keyDown(direction, on: target)
            } else {
                engine.keyUp(direction)
            }
        } else {
            let engine = LevelKeyEngine.volume
            if isDown, let display = DisplayResolver.target() {
                engine.keyDown(direction, on: display)
            } else {
                engine.keyUp(direction)
            }
        }
        // 吞掉事件，避免同时改变系统亮度/音量
        return nil
    }
}
