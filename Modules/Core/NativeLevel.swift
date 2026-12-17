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
///   （**默认 5%**）、音量 `Preferences.volumeStepPercent`（**默认 4%**）；
///   两者都 clamp 到 0...max，0 = 亮度全灭 / 音量静音。
/// - 16 档档位（`levelCount`）只剩**状态展示**用途（设置页、状态文件、静音恢复），
///   按百分比反推，不再决定 DDC 值；`ddcValue(for:level:)` 只给 `setLevel` 用。
/// - 亮度是「目标值 + 实际值」匀速追赶（与 #01-2 窗口动画共用平滑开关），
///   速率按百分比归一：每 tick 走 1% 满量程，间隔可调
///   （Preferences.chaseStepIntervalMs，默认 30ms）；音量仍是瞬时写入。
/// - 步进以**目标值**为基准累加，不是实际值：平滑追赶下实际值滞后，若基于实际值，
///   连发会退化成「按住匀速滑动」，「每按一次走一个步幅」的语义丢失。
/// **只写 DDC/CI 硬件**（VCP 0x10 / 0x62）：没有任何软件调光 / 软件音量后端。
/// #02 只管非 Apple 的外接显示器，Apple 屏（内建 / Studio Display / Sidecar）由 macOS
/// 原生接管，按键在 `KeyMonitor` 层就放行给系统了，不会走到这里。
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
    /// 唤醒后 DDC 脏读数的重读去重标记（每显示器一次，防止脏值反复触发重读）。
    /// 匀速追赶的步进间隔（每移动 **1% 显示器亮度** 的毫秒数）。
    /// 用户可调（Preferences.chaseStepIntervalMs，默认 30，1 = 最快）；每 tick 移动
    /// `max/100` 个 DDC 单位（至少 1），不同满量程的显示器速率按百分比归一。
    /// 在追赶循环启动时读取，调整后下一次动画生效。实际速率还受 DDC/CI 单次写入
    /// 耗时限制（I2C 同步写几 ms 起），间隔小于写入耗时只能逼近物理上限。
    private var dirtySyncRetry: Set<String> = []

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
    ///
    /// **唤醒后 DDC 会先回脏数据**（2026-12-17 实测 Mi Monitor：唤醒后读回
    /// max=0xFFFF=65535、cur=0 的占位回复）：若照单全收，步幅/百分比全按 65535 计算，
    /// 一步 ±3277，而显示器真实值域 0~100，写入值 ≥100 全被钳成满亮——
    /// 表现为「OSD 显示 5%（3277/65535）但屏幕全亮、按键时明暗闪烁」。
    /// 脏读数（max ≥ 0xFFFF，或超过已缓存良好值 4 倍）直接丢弃、保留唤醒前缓存，
    /// 并安排一次 1.5s 后的重读（显示器初始化完成后通常回正常值）。
    func syncFromDisplay(_ display: DisplayDevice) {
        queue.sync { syncLocked(display) }
    }

    /// 仅在自身串行队列上执行；重读回调也在同一队列，直接调用避免 queue.sync 自锁。
    private func syncLocked(_ display: DisplayDevice) {
        let key = defaultsKey(for: display)
        guard case .success(let v) = DDCController.shared.readVCP(self.channel.vcpCode, on: display.id),
              v.max > 0 else { return }
        let dirty = v.max >= 0xFFFF
            || (maxima[key].map { v.max > $0 * 4 } ?? false)
        if dirty {
            if dirtySyncRetry.insert(key).inserted {
                Diag.log("DDC \(channel.rawValue) 唤醒脏读数 max=\(v.max) cur=\(v.current)，1.5s 后重读")
                queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self else { return }
                    self.dirtySyncRetry.remove(key)
                    self.syncLocked(display)
                }
            }
            return
        }
        dirtySyncRetry.remove(key)
        let current = min(v.current, v.max)
        let mapped = Int(round(Double(current) * Double(Self.levelCount) / Double(v.max)))
        let newLevel = min(Self.levelCount, Swift.max(0, mapped))
        self.levels[key] = newLevel
        self.maxima[key] = v.max
        self.targetValues[key] = current
        self.actualValues[key] = current
        self.displayIDs[key] = display.id
        UserDefaults.standard.set(newLevel, forKey: key)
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
        apply(next, on: display)
        return next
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
        Diag.log("百分比设目标：\(channel.rawValue) display=\(display.id) \(p)% → ddc=\(value)/\(maxValue)")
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

    /// 把值写到底层显示器——**唯一的亮度/音量写入出口**，只写 DDC，不碰 Apple 屏。
    ///
    /// #02 只管理非 Apple 的外接显示器（内建屏 / iPad Sidecar / Studio Display 由 macOS
    /// 原生接管，2026-12-09 用户明确），所以这里没有第二条「软件调光」后端：
    /// 上层拿到的 `DisplayDevice` 必定已通过 `isManagedByToolbox` 过滤。
    /// - 返回值仅为是否观测到写入动作（看 IOReturn），追赶循环不依赖它判定收敛——
    ///   improved 一致性靠绝对方向逼近而非读回。
    @discardableResult
    private func writeToDisplay(_ value: Int, id: CGDirectDisplayID) -> Bool {
        if case .success = DDCController.shared.writeVCPOnly(channel.vcpCode, value: value, on: id) {
            return true
        }
        return false
    }

    /// 把 DDC 值写到显示器；音量为瞬时写入，亮度在「平滑变化」开启时匀速逼近。
    /// setLevel（16 档）与 setPercent（连续百分比）共用此路径，避免两套逻辑互相覆盖。
    private func writeValue(_ value: Int, key: String, display: DisplayDevice) {
        queue.async {
            // 瞬时路径（音量 / 平滑关闭）：直接写，目标与实际同步落定。
            guard self.channel == .brightness, Preferences.smoothAnimation else {
                self.writeToDisplay(value, id: display.id)
                self.targetValues[key] = value
                self.actualValues[key] = value
                self.displayIDs[key] = display.id
                self.postLevelDidChange(key: key)
                // 亮度 OSD 在目标值设定时弹（不是落定时），显示目标百分比。
                if self.channel == .brightness {
                    self.showBrightnessOSD(value: value, key: key, displayID: display.id)
                }
                return
            }
            // 平滑路径：只推进目标值，实际值交给匀速追赶循环。连发只是目标继续前移，
            // 追赶速度不变 —— 这正是「按键控制目标、实际匀速跟随」的设计。
            self.targetValues[key] = value
            self.displayIDs[key] = display.id
            // 没有实际值缓存（启动后首次读取 DDC 失败）时以目标为起点，保证一定会收敛。
            if self.actualValues[key] == nil { self.actualValues[key] = value }
            // 亮度 OSD 在目标值设定时弹：显示目标百分比，连发时数字跟着每次按键走。
            // 绝不放到 chaser 的落定回调里——那要等匀速追上，连发全程 OSD 都不刷新。
            self.showBrightnessOSD(value: value, key: key, displayID: display.id)
            self.startChaserIfNeeded()
        }
    }

    /// 亮度 OSD：把目标 DDC 值换算成百分比后在目标屏弹出。
    /// 只在亮度通道、目标值变化时调用；换算口径与 `postLevelDidChange` 一致（目标/max）。
    /// `BrightnessOSD.show` 内部切主线程并现读开关偏好。
    private func showBrightnessOSD(value: Int, key: String, displayID: CGDirectDisplayID) {
        guard channel == .brightness else { return }
        let maxValue = maxima[key] ?? 100
        guard maxValue > 0 else { return }
        let percent = min(100, Swift.max(0, Int(round(Double(value) * 100.0 / Double(maxValue)))))
        BrightnessOSD.shared.show(percent: percent, displayID: displayID)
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
                if self.writeToDisplay(next, id: displayID) {
                    // 只把真正写成功的值记为实际值；偶发丢包则下一步继续按绝对方向逼近。
                    self.actualValues[key] = next
                    if next == target { convergedKeys.append(key) }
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
