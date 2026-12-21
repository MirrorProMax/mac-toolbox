import Foundation

/// 把不同来源的键（K380 HID、Apple F1/F2、音量键）统一成「原生手感」：
///
/// - 单击立刻推进一个步幅（亮度默认 5%、音量默认 4% 满量程；0 = 亮度全灭 / 音量静音）；
/// - 按住约 0.45s 后开始连发，间隔从 140ms 逐渐缩短到 50ms；
/// - 抬起立即停止；1.5s 没有新按下事件才兜底松开，但 HID 键盘（K380 长按
///   只在按下/松开各发一次事件）会持续上报硬件按住状态，看门狗按时续期，
///   不会因为收不到系统连发事件而中途停住；
/// - 目标显示器在按下瞬间锁定（按住期间移动光标不会跳到另一台）；
/// - 到顶/到底停止连发，不再空写 I2C。
final class LevelKeyEngine {
    static let brightness = LevelKeyEngine(channel: .brightness)
    static let volume = LevelKeyEngine(channel: .volume)

    let channel: LevelChannel

    /// 每次实际跳档回调（用于状态文件计数）。
    var onStep: ((Int) -> Void)?

    private let queue: DispatchQueue
    private var pressedDirection: Int?
    private var targetDisplay: DisplayDevice?
    private var lastDownTime: TimeInterval = 0
    /// HID 键盘（K380 等）长按只发一次「按下」、不发系统连发事件。
    /// 由输入源提供「键是否仍物理按住」查询，看门狗靠它续期，
    /// 否则 1.5s 一到就把仍在按住的长按误判成松手，连发中途卡死。
    private var holdCheck: (() -> Bool)?
    private var repeatCount = 0
    private var repeatItem: DispatchWorkItem?
    private var releaseItem: DispatchWorkItem?

    private let newPressGap: TimeInterval = 0.45
    private let releaseTimeout: TimeInterval = 1.5
    private let initialDelay: TimeInterval = 0.45
    private let repeatBase: TimeInterval = 0.14
    private let repeatMin: TimeInterval = 0.05

    private init(channel: LevelChannel) {
        self.channel = channel
        self.queue = DispatchQueue(label: "com.example.mactoolbox.mediaassistant.keyrepeat.\(channel.rawValue)", qos: .userInteractive)
    }

    private var levelController: NativeLevel {
        channel == .brightness ? .brightness : .volume
    }

    /// - `holdCheck`：HID 设备专用的「键是否仍按住」查询。CGEventTap 路径不传，
    ///   继续用系统连发 down 事件续期；HID 路径传硬件状态，避免看门狗误杀长按。
    func keyDown(_ direction: Int, on display: DisplayDevice?, holdCheck: (() -> Bool)? = nil) {
        guard let display else { return }
        queue.async {
            let now = Date().timeIntervalSince1970
            let isNewPress = self.pressedDirection != direction
                || now - self.lastDownTime > self.newPressGap
            self.lastDownTime = now
            // 系统连发的 nil 不清掉 HID 传来的硬件按住查询，避免两种输入源互相踩踏。
            if isNewPress || holdCheck != nil { self.holdCheck = holdCheck }
            self.scheduleRelease(direction)

            guard isNewPress else { return } // 连发帧只续期，不重复跳档

            // 亮度已在最低档（0%）还按降低键 → 进入独立「黑屏」档位。
            // 只在全新按下时触发：连发到 0 后按住不放走的是上面的 isNewPress=false 分支，
            // 不会重复发信号，也不会把一次长按误判成多次「再按」。松手后再按才算新的一档。
            if self.channel == .brightness, direction < 0,
               self.levelController.targetDDC(for: display) == 0 {
                Diag.log("媒体键：亮度已在 0% 档再按降低 → 黑屏档")
                NotificationCenter.default.post(name: .toolboxBrightnessFloorDown, object: nil)
                return
            }

            self.cancelRepeat()
            self.pressedDirection = direction
            self.targetDisplay = display
            self.repeatCount = 0
            if self.fireStep(direction) {
                self.scheduleRepeat()
            }
        }
    }

    func keyUp(_ direction: Int) {
        queue.async {
            guard self.pressedDirection == direction else { return }
            self.cancelRepeat()
            self.releaseItem?.cancel()
            self.releaseItem = nil
            self.pressedDirection = nil
            self.targetDisplay = nil
            self.holdCheck = nil
        }
    }

    /// 会话是否仍有效：HID 硬件明确报告「仍按住」时无视 1.5s 兜底，
    /// 其余情况（系统连发会持续刷新 lastDownTime）维持原判据。
    private func sessionActive(_ direction: Int) -> Bool {
        guard pressedDirection == direction else { return false }
        if let holdCheck, holdCheck() { return true }
        return Date().timeIntervalSince1970 - lastDownTime < releaseTimeout
    }

    private func scheduleRelease(_ direction: Int) {
        releaseItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.queue.async {
                guard self.pressedDirection == direction else { return }
                guard self.sessionActive(direction) else {
                    self.cancelRepeat()
                    self.pressedDirection = nil
                    self.targetDisplay = nil
                    self.holdCheck = nil
                    return
                }
                // 键仍物理按住（HID 只发一次 down）：续期看门狗，连发不中断。
                Diag.log("媒体键：\(self.channel.rawValue) 长按看门狗续期（硬件仍按住）")
                self.scheduleRelease(direction)
            }
        }
        releaseItem = item
        queue.asyncAfter(deadline: .now() + releaseTimeout, execute: item)
    }

    private func scheduleRepeat() {
        repeatItem?.cancel()
        let delay = repeatCount == 0
            ? initialDelay
            : max(repeatMin, repeatBase - 0.018 * Double(repeatCount))
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.queue.async {
                guard let direction = self.pressedDirection, let display = self.targetDisplay else { return }
                guard self.sessionActive(direction) else {
                    self.cancelRepeat()
                    self.pressedDirection = nil
                    self.targetDisplay = nil
                    self.holdCheck = nil
                    return
                }
                if self.fireStep(direction, on: display) {
                    self.repeatCount += 1
                    self.scheduleRepeat()
                }
            }
        }
        repeatItem = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    @discardableResult
    private func fireStep(_ direction: Int, on display: DisplayDevice? = nil) -> Bool {
        guard let display = display ?? targetDisplay else { return false }
        // 亮度与音量都走 DDC 百分比步进（亮度默认 5%），判据统一用**目标 DDC 值**：
        // 目标一变就说明这一按真的把亮度/音量推远了，到顶/到底时目标被 clamp 不再变 → 停连发。
        // 不能比档位（一步 5% 常跨不过 16 档的取整边界，会把正常连发误判成到顶），
        // 也不能比实际值（亮度平滑追赶有滞后，受追赶速度干扰）。
        let before = levelController.targetDDC(for: display)
        let level = levelController.step(direction, on: display)
        let after = levelController.targetDDC(for: display)
        Diag.log("媒体键：\(channel.rawValue) \(direction > 0 ? "+" : "-") → ddc \(before)→\(after)（display=\(display.id)）")
        guard after != before else {
            cancelRepeat()
            return false
        }
        DebugLog.line("STEP \(channel.rawValue) dir=\(direction > 0 ? "+" : "-") ddc=\(before)→\(after) level=\(level) display=\(display.id)")
        onStep?(level)
        return true
    }

    private func cancelRepeat() {
        repeatItem?.cancel()
        repeatItem = nil
    }
}
