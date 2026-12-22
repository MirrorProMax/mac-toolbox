import CoreGraphics
import Foundation
import AppKit
import Darwin

/// #02-3 接入 Home Assistant：Home Assistant ↔ 工具箱的 MQTT 桥。
///
/// 链路：Siri(HomePod) → Apple 家庭 App → HA（HomeKit Bridge 集成）→ MQTT broker → 本桥 → 本机执行。
/// HomePod 不需要直接连显示器：命令始终落在 Mac 上，显示器跟着 Mac 联动。
/// 同一台设备（MQTT Discovery 的 device 一致）自动注册三个控制点：
/// - `light.显示器亮度`（brightness 滑条 → **归 #02 管辖的显示器**）：家庭 App 0~100
///   对应每台屏的映射下限~100（下限按显示器单独配置，如 mi monitor 0、另一台 20）。
///   **管辖范围 = 外接 + 非 Apple + 有 DDC**：内建屏、iPad Sidecar、Apple 外接屏由
///   macOS 原生接管，本桥不伸进去改（2026-12-09 用户明确 #02 只管理非 Apple 显示器）。
///   **只写目标值**：桥把每台屏的 HA 百分比按映射换算后交给 `NativeLevel` 统一追赶，
///   本桥不直接写 DDC——键盘与家庭 App 都在目标值层互动，实际值的写入只有
///   NativeLevel 一条链路，不存在两个追赶器抢总线。
///   **HA 滑条绑定目标亮度**：目标值立即上报，实际亮度不上报（本机静默向目标对齐）。
///   0 = 背光归零（DDC 亮度写 0）+ 软件调暗（SoftwareDimmer 全屏黑窗口盖住帧缓冲）。
///   Mac 侧 IODisplayWrangler/pmset 被 UURemote 挡住、DDC 电源码 0xD6 断电重启会花屏，
///   故只灭背光、控制板与视频链路全程存活；黑窗口消余光、纯 Mac 侧不碰电源码。
///   键盘把亮度降到 0 = 最低亮度档（屏幕还亮）；在 0% 档再按降低键才进入独立「黑屏」档
///   —— 黑屏是 0% 之外的额外档位（2026-12-21 用户定稿）。家庭 App 拉 0% 仍直接黑屏。
///   熄屏后任意用户活动（鼠标移动 / 按键）撤黑窗口+恢复到最低亮度档，家庭侧同步该值。
///   1~100 = 逐台映射写 DDC 亮度。
/// - `light.显示器音量`（brightness 滑条 → **显示器 DDC 音量**（NativeLevel.volume
///   通道，与 #02-2 键盘同一链路、同一台目标屏）；2026-12-07 改绑——旧口径「Mac 系统
///   输出音量」对 HDMI/DP 显示器音频不可控（Mi Monitor 实测读写均失败）且与实体名
///   语义不符；**HA 的 number 域进不了 HomeKit 桥，light 亮度滑条是家庭 App 里
///   唯一能出现滑条的形态**）
///
/// 音量开关语义：OFF = 该通道写 0，ON = 恢复上次非零值。
/// 注：曾有过独立的息屏/激活 switch 实体（`mactoolbox/display/sleep/*`），已移除；
/// 连接时会发空 retain 清理 HA 残留，息屏/唤醒走菜单入口与亮度滑条 0。
/// 2026-12-20：亮度滑条 0 用背光归零（DDC 亮度写 0）。先试过 DDC 电源码 0xD6=0x02，
/// 实测控制板断电重启后视频链路未重建→花屏（需物理关开显示器才恢复），故弃用；
/// Mac 侧 IODisplayWrangler/pmset 又被 UURemote 持续注入的 UserIsActive 挡住。
/// 2026-12-21（方案 2）：背光归零之上叠 SoftwareDimmer 全屏黑窗口消余光。
/// 键盘降到 0 只是最低亮度档（handleNativeLevel percent=0 不黑屏）；在 0% 档再按降低键，
/// LevelKeyEngine 发 .toolboxBrightnessFloorDown → brightnessFloorDown → enterSleep 进黑屏档。
/// 用户活动经 CGEventTap 检测 → 撤黑窗口+恢复最低亮度档、家庭同步该值（无需电源码/句柄重建）。
final class HADisplayBridge {
    static let shared = HADisplayBridge()

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(configChanged),
            name: .toolboxHADisplayDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nativeLevelDidChange(_:)),
            name: .toolboxNativeLevelDidChange, object: nil)
        // 亮度已在 0% 档还按降低键 → 进入独立「黑屏」档位。
        NotificationCenter.default.addObserver(
            self, selector: #selector(brightnessFloorDown),
            name: .toolboxBrightnessFloorDown, object: nil)
    }

    /// 0% 档再按降低键：进入黑屏档（与家庭 0% 同一套息屏实现）。
    /// 只在非息屏时响应；已进入黑屏再次按降低是幂等的，不重复装监听。
    @objc private func brightnessFloorDown() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isAsleep else { return }
            self.enterSleep()
        }
    }

    // MARK: - 主题约定

    private let base = "mactoolbox/display"
    private var t: (avail: String, brightCmd: String, brightSet: String, brightState: String,
                    brightBrightCmd: String, brightBrightState: String,
                    volCmd: String, volSet: String, volState: String,
                    volBrightCmd: String, volBrightState: String) {
        (
            "\(base)/availability",
            "\(base)/brightness/command", "\(base)/brightness/set",
            "\(base)/brightness/state", "\(base)/brightness/brightness_command",
            "\(base)/brightness/brightness_state",
            "\(base)/volume/command", "\(base)/volume/set",
            "\(base)/volume/state", "\(base)/volume/brightness_command",
            "\(base)/volume/brightness_state"
        )
    }

    // MARK: - 状态

    /// 菜单展示用的一行状态。
    private(set) var stateText = "未启用"
    /// 状态变化时回调（设置面板刷新用）。
    var onStateTextChange: (() -> Void)?

    private var client: MQTTClient?
    private var lastBrightness = 50
    private var lastVolume = 30
    /// 亮度滑条 0 对应的「已息屏」状态。仅主线程访问（MQTT 回调统一切主线程）。
    private var isAsleep = false
    /// 息屏期间的唤醒监听：只监听用户活动（鼠标移动 / 按键），检测到第一个活动即停用。
    /// 实测本机息屏后 CGDisplayIsAsleep 与 DDC 应答都不变化，不能靠轮询屏幕状态判断唤醒。
    private var wakeMonitorTap: CFMachPort?
    private var wakeMonitorSource: CFRunLoopSource?
    /// 唤醒后 DDC 需要一点时间恢复应答，延迟写入；新命令到达会取消旧任务。
    private var pendingBrightnessWrite: DispatchWorkItem?
    /// 本机调光回传的防抖：亮度 / 音量各自合并，按住键连发时上限约 5 次/秒。
    private var localLevelDebounce: [LevelChannel: DispatchWorkItem] = [:]
    private let localLevelDebounceMs = 200
    /// 已上报值去重：相同百分比不再重复 publish，避免 MQTT 抖动。
    private var lastPublishedBrightness: Int?
    private var lastPublishedVolume: Int?

    // MARK: - 生命周期

    func start() {
        stop()
        let host = Preferences.haHost
        guard Preferences.haEnabled, !host.isEmpty else {
            setState("未启用")
            DisplayWake.setPreventSleep(false)
            return
        }
        let client = MQTTClient(
            host: host,
            port: UInt16(clamping: Preferences.haPort),
            clientID: "mactoolbox-\(Int(Date().timeIntervalSince1970) % 100000)",
            username: Preferences.haUsername.isEmpty ? nil : Preferences.haUsername,
            password: Preferences.haPassword.isEmpty ? nil : Preferences.haPassword)
        self.client = client

        client.onStateChange = { [weak self] s in
            guard let self else { return }
            switch s {
            case .connected:
                self.setState("已连接 \(host)")
                self.onConnected()
            case .connecting:
                self.setState("连接中 \(host)")
            case .disconnected:
                self.setState("未连接（自动重连中）")
            }
        }
        client.onMessage = { [weak self] topic, payload in
            // MQTT 回调在后台队列；统一切主线程，保证 isAsleep 等状态的串行访问。
            DispatchQueue.main.async { self?.handle(topic: topic, payload: payload) }
        }
        // Discovery 的 brightness_command_topic 是独立主题，必须订阅——
        // 家庭 App 拖滑条发的是这个主题；只订阅 command_topic 会收不到具体亮度，
        // 只剩 turn_on(ON) 被当成「恢复上次亮度」，表现就是任意亮度都落到同一个值。
        client.setSubscriptions([
            t.brightSet, t.brightCmd, t.brightBrightCmd,
            t.volSet, t.volCmd, t.volBrightCmd,
        ])
        client.connect()
        if Preferences.haKeepAwake {
            DisplayWake.setPreventSleep(true)
        }
    }

    func stop() {
        stopWakeMonitor()
        SoftwareDimmer.undim()
        // 息屏（背光归零）中停用/重建桥（改配置、关 HA）必须先恢复亮度，
        // 否则屏幕停在 DDC=0 黑屏且唤醒监听已移除，用户无法恢复。
        if isAsleep {
            writeChannelDDC(.brightness, percent: lastBrightness)
            isAsleep = false
        }
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        for work in localLevelDebounce.values { work.cancel() }
        localLevelDebounce.removeAll()
        lastPublishedBrightness = nil
        lastPublishedVolume = nil
        // 先发 offline 再断开，让 HA 侧实体立刻显示不可用。
        client?.publish(topic: t.avail, payload: "offline", retain: true)
        client?.disconnect()
        client = nil
        DisplayWake.setPreventSleep(false)
    }

    /// 手动唤醒（菜单入口）。点亮并恢复到关屏前亮度、家庭同步该值。
    func wakeNow() {
        wakeFromSleep()
    }

    /// 手动息屏（菜单入口）。与亮度滑条归零等价：Mac 侧息屏、家庭同步 0%。
    func sleepNow() {
        enterSleep()
    }

    /// 通知驱动：任一配置变化即重建 / 停止，同步睡眠断言。
    @objc private func configChanged() {
        if Preferences.haEnabled {
            start()
        } else {
            stop()
            setState("未启用")
        }
    }

    /// 本机键盘 / 百分比接口改了实际亮度或音量：同步给 HA，家庭 App 滑条才会跟着动。
    /// 音量（2026-12-07 改绑）= 目标显示器的 DDC 音量，与键盘同一链路，此处直接回传。
    /// 桥自己下发命令走 DDCController、不经过 NativeLevel，因此不会形成回环。
    @objc private func nativeLevelDidChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.handleNativeLevel(note) }
    }

    private func handleNativeLevel(_ note: Notification) {
        guard let info = note.userInfo,
              let channelRaw = info[NativeLevelNotification.channel] as? String,
              let channel = LevelChannel(rawValue: channelRaw),
              let stableKey = info[NativeLevelNotification.stableKey] as? String,
              let percent = info[NativeLevelNotification.percent] as? Int else { return }

        // 键盘把亮度降到 0 = 最低亮度档（屏幕还亮着），不是黑屏。
        // 黑屏是独立档位：只有在 0% 档再按降低键（LevelKeyEngine 发 floor-down 通知）才进入。
        // 家庭侧 0% 保留给息屏，故最低亮度档上报 max(1, haP)，并记为该档唤醒目标
        // （键盘是从 0% 档进黑屏的，唤醒就回这一档：Mac 最低亮度、家庭 1%）。
        // 放在 HA guard 之前：这是 #02-1 的独立能力，不依赖 HA 是否启用/连接。
        if channel == .brightness, percent == 0,
           Self.referenceDisplay()?.stableKey == stableKey {
            if !isAsleep {
                let floorHaP = max(1, Self.haPercent(
                    fromDDCPercent: 0,
                    minLevel: Preferences.haBrightnessMin(for: stableKey),
                    maxLevel: Preferences.haBrightnessMax(for: stableKey)))
                lastBrightness = floorHaP
                localLevelDebounce[channel]?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.client != nil, Preferences.haEnabled else { return }
                    self.publishBrightnessState(floorHaP)
                    self.localLevelDebounce[channel] = nil
                }
                localLevelDebounce[channel] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(self.localLevelDebounceMs), execute: work)
            }
            return
        }

        guard Preferences.haEnabled, client != nil else { return }

        // 音量：只同步音量目标屏（与命令下发同一台），DDC 百分比即家庭滑条百分比。
        if channel == .volume {
            guard volumeTargetDisplay()?.stableKey == stableKey else { return }
            localLevelDebounce[channel]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.client != nil, Preferences.haEnabled else { return }
                self.lastVolume = max(1, percent)   // 0 = 静音/归零，不覆盖唤醒记忆值
                self.publishVolumeState(percent)
                self.localLevelDebounce[channel] = nil
            }
            localLevelDebounce[channel] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(self.localLevelDebounceMs), execute: work)
            return
        }

        // 亮度：只同步参考屏（第一台 DDC 屏）的调光：键盘/百分比调光只作用于光标屏，
        // 其它屏的调光不应污染家庭 App 的滑条。
        guard let ref = Self.referenceDisplay(), ref.stableKey == stableKey else { return }
        // 息屏中按亮度键（非零）= 唤醒：恢复关屏前亮度，不用本次档位覆盖。
        if isAsleep {
            wakeFromSleep()
            return
        }

        // 非零亮度立即记住（不 debounce）：降到 0 时要用「最后非零档」恢复。
        // debounce 只合并上报，避免连发时 MQTT 刷屏。
        let haP = Self.haPercent(fromDDCPercent: percent,
                                 minLevel: Preferences.haBrightnessMin(for: stableKey),
                                 maxLevel: Preferences.haBrightnessMax(for: stableKey))
        if haP > 0 { lastBrightness = haP }
        localLevelDebounce[channel]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.client != nil, Preferences.haEnabled else { return }
            self.publishBrightnessState(haP)
            self.localLevelDebounce[channel] = nil
        }
        localLevelDebounce[channel] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(localLevelDebounceMs), execute: work)
    }

    private func setState(_ s: String) {
        DispatchQueue.main.async {
            self.stateText = s
            self.onStateTextChange?()
        }
    }

    // MARK: - 连接成功后的握手

    private func onConnected() {
        // 重连后强制同步一次状态：即使百分比与断线前相同也要上报，避免家庭 App 停留在旧值。
        lastPublishedBrightness = nil
        lastPublishedVolume = nil
        // 1) availability
        client?.publish(topic: t.avail, payload: "online", retain: true)
        // 2) MQTT Discovery：注册/更新实体（retain，HA 重启后仍有效）
        publishDiscovery()
        // 3) 上报当前状态
        publishStates()
    }

    /// Discovery 设备标识用的参考显示器（第一台 DDC 屏，仅决定 HA 设备 uid / 家族名，
    /// 不再是音量控制目标——音量已改系统输出设备）。
    private func targetDisplay() -> DisplayDevice? {
        let all = Self.ddcDisplays()
        guard !all.isEmpty else { return nil }
        let key = Preferences.haTargetDisplay
        if !key.isEmpty, let d = all.first(where: { $0.stableKey == key }) { return d }
        return all.first
    }

    // MARK: - 亮度目标显示器与映射

    /// 亮度联动目标 = 归 #02 管辖的显示器（外接 + 非 Apple + 有 DDC）。
    ///
    /// 内建屏、iPad Sidecar（随航 / 连续互通）、Apple 外接屏（Studio Display 等）**不在此列**：
    /// 2026-12-09 用户明确 #02 只管理「非 Apple 的显示器」，那些屏由 macOS 原生接管，
    /// 家庭 App 不该伸进去改，本机也不再为它们做软件调光。
    static func brightnessTargets() -> [DisplayDevice] {
        ddcDisplays()
    }

    private static func ddcDisplays() -> [DisplayDevice] {
        DDCController.shared.externalDisplays()
    }

    /// 家庭 App 百分比 → 该屏目标 DDC 百分比（2026-12-21 用户定稿）：
    /// 家庭 0% 已被「黑屏」占用，亮度档从 1% 起。线性映射 `lo + (p-1)·(hi-lo)/99`——
    /// 家庭 1% 精确落在下限 lo（如 lo=20 → ddc 20），家庭 100% 落在上限 hi，中间等比。
    /// 结果夹紧 0~hi（DDC 不接受负值，lo 为负时底部直接落 0）。
    /// 例：lo=20、hi=100 时家庭 1 → 20、家庭 50 → 60、家庭 100 → 100。
    static func ddcPercent(fromHAPercent p: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        let clampedP = Double(min(100, max(1, p)))
        let v = Double(lo) + (clampedP - 1) * Double(hi - lo) / 99.0
        return Int(round(min(Double(hi), max(0, v))))
    }

    /// 该屏 DDC 百分比 → 家庭 App 百分比（反算，用于状态上报）。
    /// 与 ddcPercent(fromHAPercent:) 互逆：同一条线性映射反解 `p = (dd-lo)·99/(hi-lo) + 1`；
    /// DDC=lo 反算出家庭 1%（最低亮度档），DDC=hi 反算出家庭 100%。
    static func haPercent(fromDDCPercent d: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        guard hi > lo else { return d >= hi ? 100 : 1 }
        let dd = Double(min(hi, max(lo, d)))
        let v = (dd - Double(lo)) * 99.0 / Double(hi - lo) + 1.0
        return min(100, max(1, Int(round(v))))
    }

    /// 状态上报 / 本机调光同步用的参考屏：第一台**跟随联动**的屏
    /// （未勾选联动的屏不参与亮度状态口径）；一台都没勾选时退回第一台。
    private static func referenceDisplay() -> DisplayDevice? {
        let targets = brightnessTargets()
        let following = targets.filter { Preferences.haBrightnessFollow(for: $0.stableKey) }
        return following.first ?? targets.first
    }

    private func publishDiscovery() {
        let uid = targetDisplay()?.stableKey ?? "default"
        let device: [String: Any] = [
            "identifiers": ["mactoolbox_\(uid)"],
            "name": Preferences.haDeviceName,
            "manufacturer": "Mac 工具箱",
            "model": "DDC/CI",
        ]

        func lightConfig(name: String, uid: String,
                         cmd: String, state: String,
                         brightCmd: String, brightState: String) -> [String: Any] {
            [
                "name": name,
                "unique_id": uid,
                "command_topic": cmd,
                "state_topic": state,
                "brightness_command_topic": brightCmd,
                "brightness_state_topic": brightState,
                "brightness_scale": 100,
                "optimistic": false,
                "availability_topic": t.avail,
                "device": device,
            ]
        }

        client?.publish(topic: "homeassistant/light/mac_display_brightness/config",
                        payload: toJSON(lightConfig(name: "显示器亮度", uid: "mactoolbox_\(uid)_brightness",
                                                    cmd: t.brightCmd,
                                                    state: t.brightState,
                                                    brightCmd: t.brightBrightCmd, brightState: t.brightBrightState)),
                        retain: true)
        client?.publish(topic: "homeassistant/light/mac_display_volume/config",
                        payload: toJSON(lightConfig(name: "显示器音量", uid: "mactoolbox_\(uid)_volume",
                                                    cmd: t.volCmd,
                                                    state: t.volState,
                                                    brightCmd: t.volBrightCmd, brightState: t.volBrightState)),
                        retain: true)
        // 电源开关与息屏/激活 switch 均已移除：
        // 连接时发空 retain 清理 HA 里的旧 discovery，息屏/唤醒走菜单入口。
        for old in ["homeassistant/switch/mac_display_power/config",
                    "homeassistant/switch/mac_display_wake/config",
                    "homeassistant/switch/mac_display_sleep/config"] {
            client?.publish(topic: old, payload: "", retain: true)
        }
    }

    private func publishStates() {
        // 不用 CGDisplayIsAsleep 覆盖：实测本机息屏后它恒为 0，会把真实息屏状态冲掉。
        // isAsleep 由本桥状态机独占维护（MQTT 回调统一在主线程）。
        if isAsleep {
            // 息屏时不上报亮度、不读 DDC；家庭侧保持 0。
            publishBrightnessState(0)
        } else if let ref = Self.referenceDisplay(),
                  case .success(let v) = DDCController.shared.readVCP(VCPCode.luminance, on: ref.id),
                  v.max > 0 {
            let ddcPct = v.max > 0 ? Int(round(Double(v.current) * 100.0 / Double(v.max))) : 0
            let p = Self.haPercent(fromDDCPercent: ddcPct,
                                   minLevel: Preferences.haBrightnessMin(for: ref.stableKey),
                                   maxLevel: Preferences.haBrightnessMax(for: ref.stableKey))
            lastBrightness = max(1, p)          // 0 = 全暗，不作为「当前值」记忆
            publishBrightnessState(p)
        }
        // 音量 = 目标显示器的 DDC 音量（VCP 0x62，与 #02-2 键盘同一链路）。
        if let d = volumeTargetDisplay(),
           case .success(let v) = DDCController.shared.readVCP(VCPCode.volume, on: d.id),
           v.max > 0 {
            let p = Int(round(Double(v.current) * 100.0 / Double(v.max)))
            lastVolume = max(1, p)              // 0 = 静音/归零，不作为「当前值」记忆
            publishVolumeState(p)
        }
    }

    private func publishBrightnessState(_ percent: Int) {
        guard lastPublishedBrightness != percent else { return }
        lastPublishedBrightness = percent
        client?.publish(topic: t.brightBrightState, payload: "\(percent)", retain: true)
        client?.publish(topic: t.brightState, payload: percent > 0 ? "ON" : "OFF", retain: true)
    }

    private func publishVolumeState(_ percent: Int) {
        guard lastPublishedVolume != percent else { return }
        lastPublishedVolume = percent
        client?.publish(topic: t.volBrightState, payload: "\(percent)", retain: true)
        client?.publish(topic: t.volState, payload: percent > 0 ? "ON" : "OFF", retain: true)
    }

    // MARK: - 命令执行

    private func handle(topic: String, payload: Data) {
        let s = String(data: payload, encoding: .utf8) ?? ""
        Diag.log("MQTT 收到 [\(topic)] = \(s)")
        switch topic {
        case t.brightSet, t.brightCmd, t.brightBrightCmd:
            let percent: Int
            if s == "ON" { percent = lastBrightness }
            else if s == "OFF" { percent = 0 }
            else { percent = Int(s) ?? -1 }
            if percent >= 0 { setChannel(.brightness, percent: percent) }
        case t.volSet, t.volCmd, t.volBrightCmd:
            let percent: Int
            if s == "ON" { percent = lastVolume }
            else if s == "OFF" { percent = 0 }
            else { percent = Int(s) ?? -1 }
            if percent >= 0 { setChannel(.volume, percent: percent) }
        default:
            break
        }
    }

    /// 亮度通道：家庭 0% = 背光归零 + 黑窗口息屏；1~100% = 逐台映射写 DDC 亮度。
    /// - 0%：enterSleep 息屏，关屏前记录真实亮度，家庭滑条保持 0。
    /// - 息屏中收到非零：wakeFromSleep 唤醒，恢复到关屏前亮度、家庭同步该值。
    /// - 非息屏的非零→非零：只调光。
    /// 音量通道保持单台、OFF = 写 0。
    private func setChannel(_ channel: LevelChannel, percent: Int) {
        let p = min(100, max(0, percent))
        if channel == .brightness {
            pendingBrightnessWrite?.cancel()
            pendingBrightnessWrite = nil
            if p == 0 {
                enterSleep()
                return
            }
            if isAsleep {
                wakeFromSleep()
                return
            }
        }
        writeChannelDDC(channel, percent: p)
    }

    /// 家庭 0% → 背光归零（DDC 亮度写 0），装唤醒监听。
    /// 不用 DDC 电源码（0xD6）：实测 standby 会让控制板断电重启，唤醒后视频链路
    /// 未重建 → 花屏，且需物理关开显示器才能恢复。亮度写 0 只灭背光、控制板与
    /// 视频链路全程存活，唤醒写回亮度即可，无花屏。Mac 侧 IODisplayWrangler/pmset
    /// 则被 UURemote 持续注入的 UserIsActive 挡住（报成功却不黑屏），也弃用。
    private func enterSleep() {
        guard preferencesBrightnessEnabled() else { return }
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        if !isAsleep {
            let targets = Self.brightnessTargets().filter({
                Preferences.haBrightnessFollow(for: $0.stableKey)
            })
            // 关屏前读参考屏真实亮度并记住，唤醒时恢复到这个值（不是最低亮度）。
            // 只在读到非零 DDC 时覆盖：家庭 0% 时 DDC 还是原值（如100）→ 记真实亮度；
            // 键盘降到 0 时 DDC 已是 0 → 不覆盖，保留 handleNativeLevel 记的「最后非零档」，
            // 否则 max(1,0)=1 会把记忆冲成最低亮度。
            if let ref = Self.referenceDisplay(),
               case .success(let v) = DDCController.shared.readVCP(VCPCode.luminance, on: ref.id),
               v.max > 0, v.max < 0xFFFF {   // 拒收睡眠/重启时的脏读数（cur=0 max=65535）
                let ddcPct = Int(round(Double(v.current) * 100.0 / Double(v.max)))
                if ddcPct > 0 {
                    let haP = Self.haPercent(fromDDCPercent: ddcPct,
                                             minLevel: Preferences.haBrightnessMin(for: ref.stableKey),
                                             maxLevel: Preferences.haBrightnessMax(for: ref.stableKey))
                    lastBrightness = max(1, haP)
                }
            }
            for display in targets {
                NativeLevel.brightness.setPercent(0, on: display)
            }
            // DDC 背光归零之上叠软件调暗：盖黑窗口把帧缓冲压成纯黑，
            // 消除背光归零后残留的余光。纯 Mac 侧、不碰电源码，绝不花屏。
            SoftwareDimmer.dim(targets.map { $0.id })
            isAsleep = true
            startWakeMonitor()
        }
        publishBrightnessState(0)
    }

    /// 唤醒（家庭非零 / 用户活动 / 键盘亮度键 / 菜单，统一入口）：
    /// 屏幕只是背光归零、控制板与视频链路全程存活，故直接写亮度即可点亮，
    /// 无电源码重启延迟、无需重建 DDC 句柄。恢复到关屏前的亮度（enterSleep 记住的值），
    /// 家庭侧同步该值——用户从 100% 关屏，唤醒就该回到 100%，不是落最低亮度。
    private func wakeFromSleep() {
        guard isAsleep else { return }
        isAsleep = false
        stopWakeMonitor()
        SoftwareDimmer.undim()
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        writeChannelDDC(.brightness, percent: lastBrightness)
    }

    /// 亮度控制总开关：亮度键服务未启用时不该由 HA 息屏（否则亮度无法恢复）。
    private func preferencesBrightnessEnabled() -> Bool {
        Preferences.brightnessEnabled
    }

    // MARK: - 唤醒监听（用户活动 → 屏幕点亮 → 恢复关屏前亮度）

    /// 息屏期间监听用户活动作为「屏幕被唤醒」信号。本机实测息屏后
    /// CGDisplayIsAsleep / DDC 应答都不变化，无法轮询，故走 CGEventTap。
    /// listenOnly 不吞事件；检测到第一个活动立即唤醒并停用监听。
    private func startWakeMonitor() {
        stopWakeMonitor()
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                          place: .headInsertEventTap,
                                          options: .listenOnly,
                                          eventsOfInterest: mask,
                                          callback: { _, type, _, _ in
                                              if type == .tapDisabledByTimeout
                                                  || type == .tapDisabledByUserInput { return nil }
                                              DispatchQueue.main.async {
                                                  HADisplayBridge.shared.handleWakeActivity()
                                              }
                                              return nil
                                          },
                                          userInfo: nil) else {
            Diag.log("唤醒监听：CGEventTap 建立失败（辅助功能未授权？）")
            return
        }
        wakeMonitorTap = tap
        wakeMonitorSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = wakeMonitorSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        Diag.log("唤醒监听：已启动")
    }

    private func stopWakeMonitor() {
        if let tap = wakeMonitorTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = wakeMonitorSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        wakeMonitorTap = nil
        wakeMonitorSource = nil
    }

    /// 用户活动点亮屏幕：恢复到息屏前记住的亮度，家庭侧同步该值。
    private func handleWakeActivity() {
        guard isAsleep else { return }
        Diag.log("唤醒监听：检测到用户活动，恢复关屏前亮度")
        wakeFromSleep()
    }

    /// 真正执行命令并回报状态。percent 0~100。
    /// 亮度 = 全部显示器平滑追赶；**HA 滑条绑定目标亮度**——目标值立即上报，实际亮度
    /// 由本机平滑向目标对齐，中间帧不上报（HA 滑条不爬行）。
    /// 音量（2026-12-07 改绑）= 目标显示器的 DDC 音量（NativeLevel.volume，与 #02-2
    /// 键盘同一链路、瞬时写入）。系统输出音量对 HDMI/DP 显示器音频多数不可控
    /// （Mi Monitor 实测读写均失败），且与「显示器音量」实体语义不符，弃用。
    private func writeChannelDDC(_ channel: LevelChannel, percent p: Int) {
        if channel == .brightness {
            // 只写目标值：逐台跟随联动的屏按各自映射算 DDC 百分比，交给 NativeLevel 统一追赶。
            // 键盘与家庭 App 现在都在目标值层互动，实际值的 DDC/软件写入只有 NativeLevel 一条链路。
            let targets = Self.brightnessTargets().filter {
                Preferences.haBrightnessFollow(for: $0.stableKey)
            }
            for display in targets {
                let minLevel = Preferences.haBrightnessMin(for: display.stableKey)
                let maxLevel = Preferences.haBrightnessMax(for: display.stableKey)
                let targetDDCPct = Self.ddcPercent(fromHAPercent: p, minLevel: minLevel, maxLevel: maxLevel)
                NativeLevel.brightness.setPercent(targetDDCPct, on: display)
            }
            if p > 0 { lastBrightness = p }
            publishBrightnessState(p)
            return
        }

        // 音量：写目标显示器的 DDC。当前输出非显示器音频时无目标，不回报状态
        // （optimistic=false 会弹回），与键盘通道口径一致。
        // 家庭侧命令按音量「步幅」（Preferences.volumeStepPercent）四舍五入吸附到最近的
        // 步幅整数倍，哪边近吸哪边：步幅 5 时 51→50、53→55；步幅 4 时 51→52、50→52。
        // 写入、记忆、上报同一吸附值，落定回传与乐观上报相等而被去重，不会抖动。
        // 键盘链路不经此处，保持自己的步幅不受影响。
        let step = Preferences.volumeStepPercent
        let snapped = min(100, ((p + step / 2) / step) * step)
        guard let d = volumeTargetDisplay() else {
            Diag.log("MQTT 音量 无目标显示器（当前输出非显示器音频），跳过 p=\(snapped)")
            return
        }
        NativeLevel.volume.setPercent(snapped, on: d)
        if snapped > 0 { lastVolume = snapped }
        publishVolumeState(snapped)
    }

    /// 音量通道的目标显示器：与 #02-2 键盘同一台（目标屏 + 当前输出为显示器音频）。
    private func volumeTargetDisplay() -> DisplayDevice? {
        guard let d = DisplayResolver.target(), DisplayAudioGate.isDisplayOutput(d) else { return nil }
        return d
    }

    // MARK: - 工具

    private func toJSON(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}
