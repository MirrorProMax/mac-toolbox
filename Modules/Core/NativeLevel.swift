import Foundation
import AppKit

/// 控制通道：亮度 / 音量共用同一套 16 档原生手感模型。
enum LevelChannel: String {
    case brightness
    case volume

    var vcpCode: UInt8 {
        switch self {
        case .brightness: return VCPCode.luminance
        case .volume: return VCPCode.volume
        }
    }

}

/// 「原生式」16 档逻辑控制（另有 0 档：亮度全灭 / 静音）。
///
/// - 键盘只改变逻辑档位 0...16（与 macOS 音量 OSD 的 16 格一致）；
/// - 显示器 DDC 值对齐到该档区间的中点，避免贴边跳变；
/// - OSD 只在目标显示器上显示 16 格；
/// - 档位按显示器 EDID 标识分别持久化，并启动时按实际 DDC 值校准；
/// - 亮度档位之间走 DDC 值渐变（与 #02 窗口动画共用开关与时长），音量仍是瞬时写入。
/// 仍走纯硬件 DDC/CI，不做软件调光/软件音量。
final class NativeLevel {
    static let brightness = NativeLevel(channel: .brightness)
    static let volume = NativeLevel(channel: .volume)

    static let levelCount = 16

    let channel: LevelChannel

    private let queue: DispatchQueue
    private var levels: [String: Int] = [:]
    private var maxima: [String: Int] = [:]
    private var lastNonZero: [String: Int] = [:]
    /// 亮度平滑动画当前实际写入的 DDC 值（按显示器），作为下一段动画的起点。
    private var animatedValues: [String: Int] = [:]
    private var animationTimer: DispatchSourceTimer?
    /// 每次启动新动画递增；旧 timer 已入队的回调据此自行退出，不会覆盖新动画。
    private var animationID = 0

    private init(channel: LevelChannel) {
        self.channel = channel
        self.queue = DispatchQueue(label: "com.example.mactoolkit.mediaassistant.level.\(channel.rawValue)", qos: .userInteractive)
    }

    private func defaultsKey(for display: DisplayDevice) -> String {
        "NativeLevel.\(channel.rawValue).\(display.stableKey)"
    }

    /// 当前档位（0...16），没有记录时默认 8。
    func level(for display: DisplayDevice) -> Int {
        queue.sync {
            if let l = levels[defaultsKey(for: display)] { return l }
            if let stored = UserDefaults.standard.object(forKey: defaultsKey(for: display)) as? Int,
               (0...Self.levelCount).contains(stored) {
                return stored
            }
            return 8
        }
    }

    /// 启动时用显示器当前 DDC 值反推档位并缓存其最大值。
    func syncFromDisplay(_ display: DisplayDevice) {
        queue.sync {
            guard case .success(let v) = DDCController.shared.readVCP(self.channel.vcpCode, on: display.id),
                  v.max > 0 else { return }
            let mapped = Int(round(Double(v.current) * Double(Self.levelCount) / Double(v.max)))
            let newLevel = min(Self.levelCount, Swift.max(0, mapped))
            let key = defaultsKey(for: display)
            self.levels[key] = newLevel
            self.maxima[key] = v.max
            self.animatedValues[key] = v.current
            UserDefaults.standard.set(newLevel, forKey: key)
        }
    }

    /// 跳一档，返回调整后的档位。
    @discardableResult
    func step(_ direction: Int, on display: DisplayDevice) -> Int {
        let current = level(for: display)
        return setLevel(current + (direction >= 0 ? 1 : -1), on: display)
    }

    /// 直接设置档位（静音恢复用），会 clamp 到 0...16。
    @discardableResult
    func setLevel(_ level: Int, on display: DisplayDevice) -> Int {
        let key = defaultsKey(for: display)
        let next = min(Self.levelCount, Swift.max(0, level))
        queue.sync {
            self.levels[key] = next
            UserDefaults.standard.set(next, forKey: key)
        }
        apply(next, on: display)
        return next
    }

    /// 按 0~100 百分比直接设置亮度（#03 家庭灯跟随用）。
    /// 与 setLevel 共用同一套平滑动画与 DDC 写入路径，但不量化成 16 档，
    /// 让灯亮度连续变化时显示器也能连续跟随。
    @discardableResult
    func setPercent(_ percent: Int, on display: DisplayDevice) -> Int {
        guard channel == .brightness else { return percent }
        let p = min(100, Swift.max(0, percent))
        let key = defaultsKey(for: display)
        let maxValue = maxima[key] ?? 100
        let value = Int(round(Double(p) * Double(maxValue) / 100.0))
        let level = Int(round(Double(p) * Double(Self.levelCount) / 100.0))
        queue.sync {
            self.levels[key] = level
            UserDefaults.standard.set(level, forKey: key)
        }
        writeValue(value, key: key, display: display)
        return p
    }

    /// 静音切换（音量通道用）：降到 0，再按恢复上一次非零档位。
    func toggleMute(on display: DisplayDevice) {
        guard channel == .volume else { return }
        let current = level(for: display)
        if current == 0 {
            _ = setLevel(lastNonZero[display.stableKey] ?? 8, on: display)
        } else {
            lastNonZero[display.stableKey] = current
            _ = setLevel(0, on: display)
        }
    }

    private func apply(_ level: Int, on display: DisplayDevice) {
        let key = defaultsKey(for: display)
        let maxValue = maxima[key] ?? 100
        let target = Self.ddcValue(for: level, max: maxValue)
        writeValue(target, key: key, display: display)
    }

    /// 把 DDC 值写到显示器；音量为瞬时写入，亮度在「平滑变化」开启时渐变。
    /// setLevel（16 档）与 setPercent（连续百分比）共用此路径，避免两套动画互相覆盖。
    private func writeValue(_ value: Int, key: String, display: DisplayDevice) {
        queue.async {
            guard self.channel == .brightness, Preferences.smoothAnimation else {
                self.animationID += 1
                self.animationTimer?.cancel()
                self.animationTimer = nil
                _ = DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: value, on: display.id)
                self.animatedValues[key] = value
                return
            }
            self.animateBrightness(to: value, key: key, display: display)
        }
    }

    /// 在设定时长内把 DDC 值从当前实际值缓动到目标值。按住键连发时，新目标
    /// 接管正在进行的动画，从当前值继续过渡，不会跳回起点。
    private func animateBrightness(to target: Int, key: String, display: DisplayDevice) {
        animationTimer?.cancel()
        animationID += 1
        let id = animationID

        // 没有起点缓存（首次读取 DDC 失败）时直接写目标值，不能因「起点=终点」漏掉这次写入。
        let start = animatedValues[key] ?? target
        guard start != target else {
            animatedValues[key] = target
            animationTimer = nil
            _ = DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: target, on: display.id)
            return
        }

        let duration = max(0.016, Double(Preferences.animationDurationMs) / 1000)
        let startedAt = Date()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        var lastWritten = start
        timer.setEventHandler { [weak self] in
            // 只认最新一段动画；已入队的旧回调直接退出，不覆盖新目标。
            guard let self, self.animationID == id else { return }
            let elapsed = Date().timeIntervalSince(startedAt)
            let t = min(1.0, elapsed / duration)
            let eased = Self.smootherstep(t)
            let value = Int(round(Double(start) + Double(target - start) * eased))
            if value != lastWritten {
                _ = DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: value, on: display.id)
                lastWritten = value
                self.animatedValues[key] = value
            }
            if t >= 1 {
                self.animationTimer?.cancel()
                self.animationTimer = nil
            }
        }
        animationTimer = timer
        timer.resume()
    }

    /// 与 #02 窗口动画相同的五次方缓动：首尾速度为零，中段平滑加速。
    private static func smootherstep(_ t: Double) -> Double {
        t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// 0 档 = VCP 0；第 n 档（1...15）取区间中点；16 档对齐满值。
    static func ddcValue(for level: Int, max maxValue: Int) -> Int {
        let l = min(levelCount, Swift.max(0, level))
        if l == 0 { return 0 }
        if l == levelCount { return maxValue }
        return Int(round((Double(l) - 0.5) * Double(maxValue) / Double(levelCount)))
    }

    /// 状态文件摘要，例如 `level=6/16 ddc=35/100`。
    func summary(for display: DisplayDevice?) -> String {
        guard let display else { return "level=-/16 ddc=unavailable" }
        var out = "level=\(level(for: display))/\(Self.levelCount)"
        switch DDCController.shared.readVCP(channel.vcpCode, on: display.id) {
        case .success(let v): out += " ddc=\(v.current)/\(v.max)"
        case .failure(let e): out += " ddc=error(\(e.localizedDescription))"
        }
        return out
    }
}
