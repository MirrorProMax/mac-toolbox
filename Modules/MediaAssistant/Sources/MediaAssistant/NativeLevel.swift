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

    var osdKind: OSDController.Kind {
        switch self {
        case .brightness: return .brightness
        case .volume: return .volume
        }
    }

    var label: String {
        switch self {
        case .brightness: return "亮度"
        case .volume: return "音量"
        }
    }
}

/// 「原生式」16 档逻辑控制（另有 0 档：亮度全灭 / 静音）。
///
/// - 键盘只改变逻辑档位 0...16（与 macOS 音量 OSD 的 16 格一致）；
/// - 显示器 DDC 值对齐到该档区间的中点，避免贴边跳变；
/// - OSD 只在目标显示器上显示 16 格；
/// - 档位按显示器 EDID 标识分别持久化，并启动时按实际 DDC 值校准。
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
            self.levels[defaultsKey(for: display)] = newLevel
            self.maxima[self.defaultsKey(for: display)] = v.max
            UserDefaults.standard.set(newLevel, forKey: self.defaultsKey(for: display))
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
        queue.async {
            // 每档只做一次轻量 VCP 写；完整回读约 100ms，会把连发压慢
            let maxValue = self.maxima[self.defaultsKey(for: display)] ?? 100
            let target = Self.ddcValue(for: level, max: maxValue)
            _ = DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: target, on: display.id)
            DispatchQueue.main.async {
                OSDController.show(self.channel.osdKind, value: level, total: Self.levelCount, on: display.id)
            }
        }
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
