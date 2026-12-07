import Foundation

/// 把不同来源的键（K380 HID、Apple F1/F2、音量键）统一成「原生手感」：
///
/// - 单击立刻 ±1 档（16 档模型，0 档为全灭/静音）；
/// - 按住约 0.45s 后开始连发，间隔从 140ms 逐渐缩短到 50ms；
/// - 抬起立即停止；设备不发抬起事件时，1.5s 没有新按下事件才兜底松开
///   （K380 长按只在按下/松开各发一次事件，中间不发连发）；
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

    func keyDown(_ direction: Int, on display: DisplayDevice?) {
        guard let display else { return }
        queue.async {
            let now = Date().timeIntervalSince1970
            let isNewPress = self.pressedDirection != direction
                || now - self.lastDownTime > self.newPressGap
            self.lastDownTime = now
            self.scheduleRelease(direction)

            guard isNewPress else { return } // 连发帧只续期，不重复跳档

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
        }
    }

    private func scheduleRelease(_ direction: Int) {
        releaseItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.queue.async {
                guard self.pressedDirection == direction else { return }
                self.cancelRepeat()
                self.pressedDirection = nil
                self.targetDisplay = nil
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
                guard Date().timeIntervalSince1970 - self.lastDownTime < self.releaseTimeout else {
                    self.cancelRepeat()
                    self.pressedDirection = nil
                    self.targetDisplay = nil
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
        // 音量走百分比步进后，16 档档位对 3% 步长太粗（一步常跨不过档位取整边界），
        // 用档位判断「有没有变」会把正常连发误判成到顶。音量改比 DDC 实际值；
        // 亮度仍是 16 档模型，维持档位比较。
        let isVolume = channel == .volume
        let before = isVolume ? levelController.currentDDC(for: display)
                              : levelController.level(for: display)
        let level = levelController.step(direction, on: display)
        let after = isVolume ? levelController.currentDDC(for: display) : level
        Diag.log("媒体键：\(channel.rawValue) \(direction > 0 ? "+" : "-") → \(before)→\(after)（display=\(display.id)）")
        guard after != before else {
            cancelRepeat()
            return false
        }
        DebugLog.line("STEP \(channel.rawValue) dir=\(direction > 0 ? "+" : "-") level=\(level) display=\(display.id)")
        onStep?(level)
        return true
    }

    private func cancelRepeat() {
        repeatItem?.cancel()
        repeatItem = nil
    }
}
