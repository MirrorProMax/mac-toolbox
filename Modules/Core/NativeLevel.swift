import Foundation
import AppKit

/// 控制通道：亮度 / 音量共用同一套「百分比步进 + 目标/实际追赶」模型。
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

/// 亮度 / 音量控制：**按 DDC 百分比步进** + 亮度平滑追赶。
///
/// - 键盘每按一次在 DDC 值域上加减一个步幅：亮度 `Preferences.brightnessStepPercent`
///   （**默认 5%**）、音量 `Preferences.volumeStepPercent`（默认 1%）；
///   两者都 clamp 到 0...max，0 = 亮度全灭 / 音量静音。
/// - 16 档档位（`levelCount`）只剩**状态展示**用途（设置页、状态文件、静音恢复），
///   按百分比反推，不再决定 DDC 值；`ddcValue(for:level:)` 只给 `setLevel` 用。
/// - 亮度是「目标值 + 实际值」匀速追赶（与 #01-2 窗口动画共用平滑开关），
///   速率按百分比归一：每 tick 走 1% 满量程，间隔可调
///   （Preferences.chaseStepIntervalMs，默认 30ms）；音量仍是瞬时写入。
/// - 步进以**目标值**为基准累加，不是实际值：平滑追赶下实际值滞后，若基于实际值，
///   连发会退化成「按住匀速滑动」，「每按一次走一个步幅」的语义丢失。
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
    /// 「目标值 / 实际值」模型：按键（或百分比接口）只更新目标 DDC 值，
    /// 实际值由常驻追赶循环以固定速度匀速逼近目标。
    /// 按键连发只是把目标一路推远，不会重启任何动画 —— 实际值保持匀速，不再抖动。
    private var targetValues: [String: Int] = [:]
    private var actualValues: [String: Int] = [:]
    /// key → 显示器 ID：追赶循环每 tick 需要知道往哪台显示器写。
    private var displayIDs: [String: CGDirectDisplayID] = [:]
    /// 匀速追赶循环。`nil` = 未在跑；全部显示器追上各自目标后置 nil 停止。
    /// 全实例只有一个循环，每 tick 遍历所有「实际 ≠ 目标」的显示器并行推进。
    private var chaserTimer: DispatchSourceTimer?
    /// 匀速追赶的步进间隔（每移动 **1% 显示器亮度** 的毫秒数）。
    /// 用户可调（Preferences.chaseStepIntervalMs，默认 30，1 = 最快）；每 tick 移动
    /// `max/100` 个 DDC 单位（至少 1），不同满量程的显示器速率按百分比归一。
    /// 在追赶循环启动时读取，调整后下一次动画生效。实际速率还受 DDC/CI 单次写入
    /// 耗时限制（I2C 同步写几 ms 起），间隔小于写入耗时只能逼近物理上限。

    private init(channel: LevelChannel) {
        self.channel = channel
        self.queue = DispatchQueue(label: "com.example.mactoolbox.mediaassistant.level.\(channel.rawValue)", qos: .userInteractive)
    }

    private func defaultsKey(for display: DisplayDevice) -> String {
        "NativeLevel.\(channel.rawValue).\(display.stableKey)"
    }

    /// 实际值落定后发一条通知，供 HA 桥把本机调光同步到家庭 App。
    /// 用全局队列投递，绝不阻塞 DDC 追赶队列；空闲时不产生任何开销。
    private func postLevelDidChange(key: String) {
        guard let value = actualValues[key] else { return }
        let displayID = displayIDs[key]
        let maxValue = maxima[key] ?? 100
        guard maxValue > 0 else { return }
        let percent = min(100, Swift.max(0, Int(round(Double(value) * 100.0 / Double(maxValue)))))
        let prefix = "NativeLevel.\(channel.rawValue)."
        let stableKey = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
        let channelRaw = channel.rawValue
        DispatchQueue.global(qos: .utility).async {
            NotificationCenter.default.post(
                name: .toolboxNativeLevelDidChange,
                object: nil,
                userInfo: [
                    NativeLevelNotification.channel: channelRaw,
                    NativeLevelNotification.stableKey: stableKey,
                    NativeLevelNotification.percent: percent,
                ])
        }
        // 音量落定时弹 OSD（在目标屏上显示真实 DDC 百分比）。切主线程由 VolumeOSD 自己做。
        if channel == .volume {
            VolumeOSD.shared.show(percent: percent, displayID: displayID)
        }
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

    /// 当前实际 DDC 值（优先实际值缓存，无缓存从档位反推）。
    /// 注意：连发判据用的是 `targetDDC`，不是它——亮度平滑追赶时实际值滞后于目标。
    func currentDDC(for display: DisplayDevice) -> Int {
        let key = defaultsKey(for: display)
        let fallbackLevel = level(for: display)
        return queue.sync {
            self.actualValues[key] ?? Self.ddcValue(for: fallbackLevel, max: self.maxima[key] ?? 100)
        }
    }

    /// 当前目标 DDC 值（平滑追赶还没追上时，这是最终要去的位置）。
    ///
    /// 连发判据用它而不是实际值：亮度走平滑追赶，实际值天然滞后目标，用实际值判断
    /// 「这次按下有没有推动」会受追赶速度干扰；目标的语义才是「这一按把亮度推到了哪」。
    func targetDDC(for display: DisplayDevice) -> Int {
        let key = defaultsKey(for: display)
        let cached: Int? = queue.sync { self.targetValues[key] }
        return cached ?? currentDDC(for: display)
    }

    /// 目标值换算的百分比（0~100），供菜单状态文案用。
    /// 16 档档位在 5% 步幅下粒度太粗（一步常跨不过 1/16），拿档位显示会出现
    /// 「按了却看不出变化」，所以菜单一律显示真实百分比。
    func percent(for display: DisplayDevice) -> Int {
        let key = defaultsKey(for: display)
        let fallbackLevel = level(for: display)
        let maxValue: Int = queue.sync { maxima[key] ?? 100 }
        let value: Int = queue.sync {
            self.targetValues[key]
                ?? self.actualValues[key]
                ?? Self.ddcValue(for: fallbackLevel, max: maxValue)
        }
        guard maxValue > 0 else { return 0 }
        return min(100, Swift.max(0, Int(round(Double(value) * 100.0 / Double(maxValue)))))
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
            self.targetValues[key] = v.current
            self.actualValues[key] = v.current
            self.displayIDs[key] = display.id
            UserDefaults.standard.set(newLevel, forKey: key)
        }
    }

    /// 跳一步，返回调整后的档位（16 档，仅供状态显示/OSD 反推）。
    ///
    /// 亮度与音量**统一按 DDC 百分比步进**（2026-12-08）：亮度原走 16 档中点映射
    /// （每档 1/16 ≈ 6.25%），粒度与用户直觉不符也无法细调；现改为
    /// `next = 目标 ± max × stepPercent / 100`，亮度默认 5%（`Preferences.brightnessStepPercent`）。
    /// 档位缓存仅按百分比反推，不再参与 DDC 值计算。
    @discardableResult
    func step(_ direction: Int, on display: DisplayDevice) -> Int {
        stepByPercent(direction, on: display)
    }

    /// 按 DDC 百分比步进：`next = base ± max(1, round(max × stepPercent / 100))`，clamp 到 0...max。
    ///
    /// - `base` 优先取**目标值**（不是实际值）：平滑追赶下实际值滞后，若每步都从实际值
    ///   加减，连发时目标会被反复重置成「实际 ± 步幅」，连发退化成「按住匀速滑动」，
    ///   「每按一次走 5%」的语义丢失。以目标为基准，每次按下都真实推进一个步幅。
    /// - 目标/实际都无缓存（首次按键）时用档位反推兜底；`level(for:)` 自己会 `queue.sync`，
    ///   必须在进入 `queue.sync` 闭包之前算好，否则同队列自锁。
    @discardableResult
    private func stepByPercent(_ direction: Int, on display: DisplayDevice) -> Int {
        let key = defaultsKey(for: display)
        let maxValue: Int = queue.sync { maxima[key] ?? 100 }
        let percent = channel == .brightness
            ? Preferences.brightnessStepPercent
            : Preferences.volumeStepPercent
        let delta = Swift.max(1, Int((Double(maxValue) * Double(percent) / 100.0).rounded()))
        let fallbackLevel = level(for: display)
        let base: Int = queue.sync {
            self.targetValues[key]
                ?? self.actualValues[key]
                ?? Self.ddcValue(for: fallbackLevel, max: maxValue)
        }
        let next = Swift.min(maxValue, Swift.max(0, base + (direction >= 0 ? delta : -delta)))
        let mapped = min(Self.levelCount,
                         Swift.max(0, Int(round(Double(next) * Double(Self.levelCount) / Double(maxValue)))))
        queue.sync {
            self.levels[key] = mapped
            UserDefaults.standard.set(mapped, forKey: key)
        }
        // 按键一改目标就立刻通知 #02-3「用户接管」（桥只处理 brightness 通道）：
        // 家庭 App 刚把亮度拖到某处、用户马上按键时，桥的追赶器必须立刻停手，
        // 否则那段还在跑的追赶会覆盖用户刚调出来的亮度。
        postUserTakeover(key: key)
        writeValue(next, key: key, display: display)
        return mapped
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
        postUserTakeover(key: key)
        apply(next, on: display)
        return next
    }

    /// 告诉外部（#02-3 家庭 App 桥）「用户开始调光了，立刻停手」。
    ///
    /// 落定通知 `.toolboxNativeLevelDidChange` 要等整段追赶收敛才发，太晚：家庭 App
    /// 刚把亮度拖到 0，用户马上按 +，桥的追赶器仍在每 120ms 写一帧 0，会把用户刚调亮的
    /// 结果吃掉。所以按键/菜单一改目标就发这条。连发期间每 140ms 一条，订阅方只做
    /// 「取消该屏追赶」（幂等），成本可忽略。
    private func postUserTakeover(key: String) {
        let prefix = "NativeLevel.\(channel.rawValue)."
        let stableKey = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
        let channelRaw = channel.rawValue
        NotificationCenter.default.post(
            name: .toolboxNativeLevelWillChange,
            object: nil,
            userInfo: [
                NativeLevelNotification.channel: channelRaw,
                NativeLevelNotification.stableKey: stableKey,
            ])
    }

    /// 外部组件（#02-3 家庭 App 桥）绕过本类直接写了 DDC 之后，把真实写入登记回缓存。
    ///
    /// 不同步就会出现「家庭 App 把亮度从 100 调到 0，键盘按 + 没反应、按 − 突然变亮到 91」
    /// （2026-12-08 用户实测）：桥只写了硬件，本类的档位仍是 16（=100%）、实际值仍是 100。
    /// 按 + 时目标 = 16 档 = 100，又等于缓存的实际值 → 追赶循环判定「已到位」，一个字节
    /// 都不写（看起来没反应）；按 − 时目标算成 15 档 = 91，从缓存的实际值 100 往下追 →
    /// 亮度从 0 猛跳到 91。
    ///
    /// - 只更新内存缓存与档位持久化，**不写 DDC、不发任何通知**——通知会让 #02-3 把值
    ///   再发回家庭 App，形成回环。
    /// - 本类自己的追赶仍在跑（用户正按着键，目标 ≠ 实际）时直接放弃登记：用户的动作
    ///   优先，外部追赶器会由 `.toolboxNativeLevelWillChange` 取消，不用它来纠正缓存。
    func adoptExternalWrite(ddcValue: Int, max maxValue: Int, on display: DisplayDevice) {
        guard maxValue > 0 else { return }
        let key = defaultsKey(for: display)
        let clamped = min(maxValue, Swift.max(0, ddcValue))
        let level = min(Self.levelCount,
                        Swift.max(0, Int(round(Double(clamped) * Double(Self.levelCount) / Double(maxValue)))))
        queue.async {
            if let target = self.targetValues[key], let actual = self.actualValues[key], target != actual {
                return
            }
            let levelChanged = self.levels[key] != level
            self.levels[key] = level
            self.maxima[key] = maxValue
            self.targetValues[key] = clamped
            self.actualValues[key] = clamped
            self.displayIDs[key] = display.id
            UserDefaults.standard.set(level, forKey: key)
            if levelChanged {
                Diag.log("外部写入登记：\(self.channel.rawValue) ddc=\(clamped)/\(maxValue) → level=\(level)")
            }
        }
    }

    /// 按 0~100 百分比直接设置（连续百分比控制用，不量化到 16 档）。
    /// 亮度与音量共用：音量为瞬时写（writeValue 的瞬时路径），亮度按开关走平滑。
    @discardableResult
    func setPercent(_ percent: Int, on display: DisplayDevice) -> Int {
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

    /// 把 DDC 值写到显示器；音量为瞬时写入，亮度在「平滑变化」开启时匀速逼近。
    /// setLevel（16 档）与 setPercent（连续百分比）共用此路径，避免两套逻辑互相覆盖。
    private func writeValue(_ value: Int, key: String, display: DisplayDevice) {
        queue.async {
            // 瞬时路径（音量 / 平滑关闭）：直接写，目标与实际同步落定。
            guard self.channel == .brightness, Preferences.smoothAnimation else {
                _ = DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: value, on: display.id)
                self.targetValues[key] = value
                self.actualValues[key] = value
                self.postLevelDidChange(key: key)
                return
            }
            // 平滑路径：只推进目标值，实际值交给匀速追赶循环。连发只是目标继续前移，
            // 追赶速度不变 —— 这正是「按键控制目标、实际匀速跟随」的设计。
            self.targetValues[key] = value
            self.displayIDs[key] = display.id
            // 没有实际值缓存（启动后首次读取 DDC 失败）时以目标为起点，保证一定会收敛。
            if self.actualValues[key] == nil { self.actualValues[key] = value }
            self.startChaserIfNeeded()
        }
    }

    /// 启动（或确认正在跑）匀速追赶循环。
    ///
    /// 循环按 `Preferences.chaseStepIntervalMs`（默认 30ms，可调至 1ms）把**所有**
    /// 「实际 ≠ 目标」的显示器各向目标移动 1% 满量程（`max/100` 个 DDC 单位，至少 1），
    /// 匀速、无死区、多显示器并行推进，不同满量程走完时间一致：
    /// - 每次写入都真实改变亮度，不存在插值取整造成的「多帧不动 + 突然跳变」；
    /// - 目标中途被推进（连发 / 百分比接口）时循环不重启，速度保持恒定；
    /// - 全部显示器追上各自目标后自动停止。
    private func startChaserIfNeeded() {
        guard chaserTimer == nil else { return }    // 已在追，目标值变化下一 tick 自然生效
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(max(1, Preferences.chaseStepIntervalMs)))
        timer.setEventHandler { [weak self] in
            guard let self else { timer.cancel(); return }
            var anyPending = false
            var convergedKeys: [String] = []
            // 遍历所有已知显示器：各自独立匀速逼近，互不阻塞（否则第二台的目标永远无人推进）。
            for (key, target) in self.targetValues {
                guard let actual = self.actualValues[key],
                      let displayID = self.displayIDs[key] else { continue }
                if actual == target { continue }
                anyPending = true
                // 每 tick 移动 1% 满量程（max/100，至少 1）：不同满量程的显示器
                // 速率按百分比归一，走完时间一致；步长每次 tick 现算，改间隔即改速率。
                let maxValue = self.maxima[key] ?? 100
                let stepSize = Swift.max(1, Int((Double(maxValue) / 100.0).rounded()))
                let next = target > actual
                    ? Swift.min(target, actual + stepSize)
                    : Swift.max(target, actual - stepSize)
                switch DDCController.shared.writeVCPOnly(self.channel.vcpCode, value: next, on: displayID) {
                case .success:
                    // 只把真正写成功的值记为实际值；偶发丢包则下一步继续按绝对方向逼近。
                    self.actualValues[key] = next
                    if next == target { convergedKeys.append(key) }
                case .failure:
                    break
                }
            }
            // 只在真正追上目标的那一刻发一次：连发期间目标不断前移，chaser 不收敛，
            // 因此按住键连发全程只产生一条通知，不会刷屏。
            for key in convergedKeys { self.postLevelDidChange(key: key) }
            if !anyPending {
                timer.cancel()
                self.chaserTimer = nil
            }
        }
        chaserTimer = timer
        timer.resume()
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
