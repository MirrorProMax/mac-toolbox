import CoreGraphics
import Foundation
import AppKit
import Darwin

/// #02-3 接入 Home Assistant：Home Assistant ↔ 工具箱的 MQTT 桥。
///
/// 链路：Siri(HomePod) → Apple 家庭 App → HA（HomeKit Bridge 集成）→ MQTT broker → 本桥 → 本机执行。
/// HomePod 不需要直接连显示器：命令始终落在 Mac 上，显示器跟着 Mac 联动。
/// 同一台设备（MQTT Discovery 的 device 一致）自动注册三个控制点：
/// - `light.显示器亮度`（brightness 滑条 → 全部显示器）：**亮度联动所有显示器**，
///   家庭 App 0~100 直接对应每台显示器的映射下限~100（下限按显示器单独配置，
///   如 mi monitor 0、iPad 扩展屏 20 —— 家庭调到 0 时 mi 到 0、iPad 到 20）。
///   **平滑变化**：每台屏一个 BrightnessChaser（「目标 + 实际」逐帧逼近，120ms/帧，
///   大距离 6 帧走完）；拖滑条连发命令只更新目标不重启动画，键盘手动调光会取消追赶。
///   **HA 滑条绑定目标亮度**：目标值立即上报，实际亮度不上报（本机静默向目标对齐）。
///   0 = 各屏最暗（不再息屏；息屏由菜单「手动息屏」承担）；
///   从 0 调到 1~100 = 唤醒一次后写亮度。
///   DDC 外接屏走 0x10，iPad Sidecar 等无 DDC 的虚拟屏走 CoreDisplay 软件调光。
/// - `light.显示器音量`（brightness 滑条 → **显示器 DDC 音量**（NativeLevel.volume
///   通道，与 #02-2 键盘同一链路、同一台目标屏）；2026-12-07 改绑——旧口径「Mac 系统
///   输出音量」对 HDMI/DP 显示器音频不可控（Mi Monitor 实测读写均失败）且与实体名
///   语义不符；**HA 的 number 域进不了 HomeKit 桥，light 亮度滑条是家庭 App 里
///   唯一能出现滑条的形态**）
///
/// 音量开关语义：OFF = 该通道写 0，ON = 恢复上次非零值。
/// 注：曾有过独立的息屏/激活 switch 实体（`mactoolbox/display/sleep/*`），已移除；
/// 连接时会发空 retain 清理 HA 残留，息屏/唤醒走菜单入口与亮度滑条 0。
final class HADisplayBridge {
    static let shared = HADisplayBridge()

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(configChanged),
            name: .toolboxHADisplayDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nativeLevelDidChange(_:)),
            name: .toolboxNativeLevelDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nativeLevelWillChange(_:)),
            name: .toolboxNativeLevelWillChange, object: nil)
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
    /// 各显示器亮度通道 DDC 最大值缓存（stableKey → max；首次写入时读取）。
    private var brightnessMaxByDisplay: [String: Int] = [:]
    /// 亮度滑条 0 对应的「已息屏」状态。仅主线程访问（MQTT 回调统一切主线程）。
    private var isAsleep = false
    /// 唤醒后 DDC 需要一点时间恢复应答，延迟写入；新命令到达会取消旧任务。
    private var pendingBrightnessWrite: DispatchWorkItem?
    /// 本机调光回传的防抖：亮度 / 音量各自合并，按住键连发时上限约 5 次/秒。
    private var localLevelDebounce: [LevelChannel: DispatchWorkItem] = [:]
    private let localLevelDebounceMs = 200
    /// 进行中的亮度平滑追赶器（stableKey → chaser）。仅主线程访问（MQTT 回调统一切主线程）。
    private var chasers: [String: BrightnessChaser] = [:]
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

    /// 取消全部亮度追赶器（桥停止 / 手动息屏 / 手动唤醒时调用）。
    private func cancelAllChasers() {
        for c in chasers.values { c.cancel() }
        chasers.removeAll()
    }

    func stop() {
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        cancelAllChasers()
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

    /// 手动唤醒（菜单入口）。与亮度滑条 0→非零 等价，同步 HA 状态。
    func wakeNow() {
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        isAsleep = false
        DisplayWake.wakeDisplay()
        publishBrightnessState(lastBrightness)
    }

    /// 手动息屏（菜单入口）。与亮度滑条归零等价，同步 HA 状态。
    func sleepNow() {
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        cancelAllChasers()
        isAsleep = true
        DisplayWake.sleepDisplay()
        publishBrightnessState(0)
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

    /// 本机用户开始调光（按键 / 菜单）：立刻取消该屏的家庭 App 追赶。
    /// 落定通知要等追赶收敛才来，等它取消太晚——家庭 App 刚拖到 0、用户马上按 +，
    /// 追赶器还会继续每 120ms 写一帧 0，把用户刚调亮的画面吃掉。只处理亮度通道。
    @objc private func nativeLevelWillChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, Preferences.haEnabled,
                  let info = note.userInfo,
                  let channelRaw = info[NativeLevelNotification.channel] as? String,
                  LevelChannel(rawValue: channelRaw) == .brightness,
                  let stableKey = info[NativeLevelNotification.stableKey] as? String else { return }
            guard let chaser = self.chasers.removeValue(forKey: stableKey) else { return }
            chaser.cancel()
            Diag.log("MQTT 亮度：用户接管 \(stableKey)，取消家庭 App 追赶")
        }
    }

    private func handleNativeLevel(_ note: Notification) {
        guard Preferences.haEnabled, client != nil,
              let info = note.userInfo,
              let channelRaw = info[NativeLevelNotification.channel] as? String,
              let channel = LevelChannel(rawValue: channelRaw),
              let stableKey = info[NativeLevelNotification.stableKey] as? String,
              let percent = info[NativeLevelNotification.percent] as? Int else { return }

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
        // 本地能把亮度写进去说明显示器已在工作，清掉可能过期的睡眠标记。
        if isAsleep && percent > 0 { isAsleep = false }
        // 用户手动调光 = 接管该屏：终止其家庭 App 追赶，避免动画和手动操作打架。
        chasers[stableKey]?.cancel()
        chasers.removeValue(forKey: stableKey)

        localLevelDebounce[channel]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.client != nil, Preferences.haEnabled else { return }
            // DDC 百分比 → 家庭滑条百分比（按该屏映射上下限反算），保持两端口径一致。
            let haP = Self.haPercent(fromDDCPercent: percent,
                                     minLevel: Preferences.haBrightnessMin(for: stableKey),
                                     maxLevel: Preferences.haBrightnessMax(for: stableKey))
            self.lastBrightness = max(1, haP)   // 0 只表示全暗，不覆盖唤醒记忆值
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

    /// 无 DDC 的软件调光屏 stableKey 前缀：虚拟外接屏（iPad Sidecar / AirPlay 扩展）
    /// 与内建屏。这些屏没有 DDC/CI，亮度走 CoreDisplay 用户亮度（不是背光硬件值）。
    private static let virtualKeyPrefix = "V-"
    private static let builtinKeyPrefix = "B-"

    /// 亮度联动目标 = 全部显示器：DDC 外接屏 + 无 DDC 的软件调光屏
    /// （iPad Sidecar 等虚拟外接屏 + Mac 内建屏）。都在映射列表里，可逐屏配上下限。
    static func brightnessTargets() -> [DisplayDevice] {
        var targets = ddcDisplays()
        let knownIDs = Set(targets.map { $0.id })
        var online: [CGDirectDisplayID] = []
        var count: UInt32 = 0
        CGGetOnlineDisplayList(32, &online, &count)
        for id in online.prefix(Int(count)) where knownIDs.contains(id) == false {
            let isBuiltin = CGDisplayIsBuiltin(id) != 0
            let vendor = CGDisplayVendorNumber(id)
            let serial = CGDisplaySerialNumber(id)
            let name = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id
            })?.localizedName ?? "Display \(id)"
            targets.append(DisplayDevice(
                id: id,
                name: name,
                vendor: vendor,
                serial: serial,
                stableKey: String(format: "\(isBuiltin ? builtinKeyPrefix : virtualKeyPrefix)%04X-%08X", vendor, serial),
                avService: NSNull() as CFTypeRef,
                chip: 0))
        }
        return targets
    }

    private static func ddcDisplays() -> [DisplayDevice] {
        DDCController.shared.externalDisplays()
    }

    static func isVirtualDisplay(_ d: DisplayDevice) -> Bool {
        d.stableKey.hasPrefix(virtualKeyPrefix) || d.stableKey.hasPrefix(builtinKeyPrefix)
    }

    /// 家庭 App 百分比 → 该屏目标 DDC 百分比（2026-12-07 用户定稿）：
    /// 一条线性等比映射 `lo + p·(hi-lo)/100`——最低/最高即「家庭 0 / 100 对应的显示器亮度」，
    /// 中间等比变化；结果夹紧 0~hi（DDC 不接受负值，最低为负时底部直接落 0）。
    /// 例：lo=-10、hi=100 时家庭 0 → 0、家庭 5 → 0、家庭 10 → 1、家庭 100 → 100。
    static func ddcPercent(fromHAPercent p: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        let clampedP = Double(min(100, max(0, p)))
        let v = Double(lo) + clampedP * Double(hi - lo) / 100.0
        return Int(round(min(Double(hi), max(0, v))))
    }

    /// 该屏 DDC 百分比 → 家庭 App 百分比（反算，用于状态上报）。
    /// 与 ddcPercent(fromHAPercent:) 互逆：同一条线性映射反解 `p = (dd-lo)·100/(hi-lo)`；
    /// 最低为负时 DDC 0 反算出家庭 |lo|·100/(hi-lo)（正向该段都落 0，取反解值）。
    static func haPercent(fromDDCPercent d: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        guard hi > lo else { return d >= hi ? 100 : 0 }
        let dd = Double(min(hi, max(0, d)))
        let v = (dd - Double(lo)) * 100.0 / Double(hi - lo)
        return min(100, max(0, Int(round(v))))
    }

    /// 状态上报 / 本机调光同步用的参考屏：第一台**跟随联动**的 DDC 屏
    /// （未勾选联动的屏不参与亮度状态口径）；一台都没有时退回第一台任意屏。
    private static func referenceDisplay() -> DisplayDevice? {
        let targets = brightnessTargets()
        let following = targets.filter { Preferences.haBrightnessFollow(for: $0.stableKey) }
        return following.first(where: { !isVirtualDisplay($0) }) ?? following.first ?? targets.first
    }

    // MARK: - 虚拟屏软件亮度（CoreDisplay 私有符号，dlopen 动态解析，缺失则静默跳过）

    private static let coreDisplayLib: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)

    private static let setSoftwareBrightnessFn: (@convention(c) (CGDirectDisplayID, Float) -> Int32)? = {
        guard let lib = coreDisplayLib,
              let sym = dlsym(lib, "CoreDisplay_DisplaySetUserBrightness") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
    }()

    /// 写虚拟屏用户亮度（0~1）。返回描述性结果码（日志用）。追赶器也会调用。
    static func setSoftwareBrightness(_ value: Float, on id: CGDirectDisplayID) -> String {
        guard let fn = setSoftwareBrightnessFn else { return "no-sym" }
        return fn(id, value) == 0 ? "ok" : "err"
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
        isAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        if isAsleep {
            // 息屏时 DDC 停止应答，不读亮度；上报 0，保留上次非零值用于唤醒恢复。
            publishBrightnessState(0)
        } else if let ref = Self.referenceDisplay(), !Self.isVirtualDisplay(ref),
                  case .success(let v) = DDCController.shared.readVCP(VCPCode.luminance, on: ref.id),
                  v.max > 0 {
            brightnessMaxByDisplay[ref.stableKey] = v.max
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

    /// 亮度通道：**0~100 直接对应每台显示器的 min~100**（家庭 0 = 该屏最暗，不再息屏；
    /// 息屏改由菜单「手动息屏」承担）。0→非零 = 若 Mac/显示器正在睡眠则唤醒一次；
    /// 非零之间 = 只调光。音量通道保持单台、OFF = 写 0。
    private func setChannel(_ channel: LevelChannel, percent: Int) {
        let p = min(100, max(0, percent))
        if channel == .brightness {
            pendingBrightnessWrite?.cancel()
            pendingBrightnessWrite = nil
            let needsWake = isAsleep && p > 0
            isAsleep = false
            if needsWake {
                DisplayWake.wakeDisplay()
                // 目标亮度立即上报，滑条立刻响应；DDC 等显示器恢复应答后再开始追赶。
                publishBrightnessState(p)
                let work = DispatchWorkItem { [weak self] in
                    self?.startBrightnessChase(percent: p)
                }
                pendingBrightnessWrite = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
                return
            }
        }
        writeChannelDDC(channel, percent: p)
    }

    /// 真正执行命令并回报状态。percent 0~100。
    /// 亮度 = 全部显示器平滑追赶；**HA 滑条绑定目标亮度**——目标值立即上报，实际亮度
    /// 由本机平滑向目标对齐，中间帧不上报（HA 滑条不爬行）。
    /// 音量（2026-12-07 改绑）= 目标显示器的 DDC 音量（NativeLevel.volume，与 #02-2
    /// 键盘同一链路、瞬时写入）。系统输出音量对 HDMI/DP 显示器音频多数不可控
    /// （Mi Monitor 实测读写均失败），且与「显示器音量」实体语义不符，弃用。
    private func writeChannelDDC(_ channel: LevelChannel, percent p: Int) {
        if channel == .brightness {
            startBrightnessChase(percent: p)
            if p > 0 { lastBrightness = p }
            publishBrightnessState(p)
            return
        }

        // 音量：写目标显示器的 DDC。当前输出非显示器音频时无目标，不回报状态
        // （optimistic=false 会弹回），与键盘通道口径一致。
        guard let d = volumeTargetDisplay() else {
            Diag.log("MQTT 音量 无目标显示器（当前输出非显示器音频），跳过 p=\(p)")
            return
        }
        NativeLevel.volume.setPercent(p, on: d)
        if p > 0 { lastVolume = p }
        publishVolumeState(p)
    }

    /// 音量通道的目标显示器：与 #02-2 键盘同一台（目标屏 + 当前输出为显示器音频）。
    private func volumeTargetDisplay() -> DisplayDevice? {
        guard let d = DisplayResolver.target(), DisplayAudioGate.isDisplayOutput(d) else { return nil }
        return d
    }

    /// 家庭亮度命令 → 全部**跟随联动**的显示器平滑追赶（「目标 + 实际」，FrameChaser 同款思路）。
    /// 已在追赶的屏只更新目标（拖滑条连发命令不重启动画）。
    /// HA 状态绑定目标亮度：目标已由 writeChannelDDC 立即上报，追赶过程不再发任何状态。
    private func startBrightnessChase(percent p: Int) {
        let targets = Self.brightnessTargets().filter {
            Preferences.haBrightnessFollow(for: $0.stableKey)
        }
        // 清掉已不在目标列表里的追赶器（屏被拔掉 / 取消勾选联动）。
        let validKeys = Set(targets.map { $0.stableKey })
        for key in chasers.keys where !validKeys.contains(key) {
            chasers.removeValue(forKey: key)?.cancel()
        }
        guard !targets.isEmpty else { return }
        for display in targets {
            let minLevel = Preferences.haBrightnessMin(for: display.stableKey)
            let maxLevel = Preferences.haBrightnessMax(for: display.stableKey)
            let target = Self.ddcPercent(fromHAPercent: p, minLevel: minLevel, maxLevel: maxLevel)
            if let existing = chasers[display.stableKey] {
                existing.retarget(to: target)
                continue
            }
            let chaser = BrightnessChaser(display: display,
                                          isVirtual: Self.isVirtualDisplay(display),
                                          targetDDCPct: target)
            chaser.onFinish = { [weak self, weak chaser] ddcPct, max in
                self?.handleChaseFinish(display: display, ddcPct: ddcPct, max: max)
            }
            chasers[display.stableKey] = chaser
            chaser.start()
        }
    }

    /// 追赶完成（主线程）：缓存 max；参考屏到达后按映射反算上报一次最终校准
    /// （正常应与目标一致，防止舍入漂移；过程帧一律不上报）。
    private func handleChaseFinish(display: DisplayDevice, ddcPct: Int, max: Int) {
        if max > 0 { brightnessMaxByDisplay[display.stableKey] = max }
        chasers[display.stableKey] = nil
        guard let ref = Self.referenceDisplay(), ref.stableKey == display.stableKey else { return }
        let minLevel = Preferences.haBrightnessMin(for: display.stableKey)
        let maxLevel = Preferences.haBrightnessMax(for: display.stableKey)
        publishBrightnessState(Self.haPercent(fromDDCPercent: ddcPct,
                                              minLevel: minLevel, maxLevel: maxLevel))
    }

    // MARK: - 工具

    private func toJSON(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}

// MARK: - 亮度平滑追赶器（「目标 + 实际」）

/// 家庭 App 亮度命令的平滑动画，与窗口 FrameChaser 同一套思路：
/// 每个跟随联动的显示器一个实例，维护「目标 DDC 百分比」与「实际 DDC 百分比」模型，
/// 定时把实际向目标步进一格并写入，直到追上。
/// - 拖滑条连发命令不重启动画：已存在的追赶器只更新目标。
/// - 「实际」是软件模型：起点读一次真实 DDC 值（顺带拿 max），之后不再逐帧读
///   （DDC 读取要上百 ms）；外部改动（键盘调光）会取消追赶，模型不会长期失真。
/// - HA 滑条绑定目标亮度：追赶过程不产生任何状态上报，只触发 onFinish 最终校准。
/// - 状态变更全部在串行 chaseQueue 上执行；retarget/cancel 可从主线程调用（加锁保护）。
final class BrightnessChaser {
    /// 到达目标回调（主线程）。cancel 不触发。
    var onFinish: ((_ ddcPct: Int, _ max: Int) -> Void)?

    private let display: DisplayDevice
    private let isVirtual: Bool
    private let lock = NSLock()
    private var targetDDCPct: Int
    private var cancelled = false
    // 以下仅在 chaseQueue 上访问
    private var actualDDCPct = 0
    private var maxVal = 0
    private var timer: DispatchSourceTimer?

    private static let chaseQueue = DispatchQueue(
        label: "com.example.mactoolbox.ha-brightness-chase", qos: .userInitiated)
    /// 帧间隔与步长：120ms 一帧，大距离 6 帧走完（0→100 约 0.7s），小距离至少 1。
    private let tickMs = 120
    private let frameDivisor = 6

    init(display: DisplayDevice, isVirtual: Bool, targetDDCPct: Int) {
        self.display = display
        self.isVirtual = isVirtual
        self.targetDDCPct = targetDDCPct
    }

    // MARK: 主线程 API

    /// 更新目标（任意线程，加锁）。
    func retarget(to pct: Int) {
        lock.lock()
        targetDDCPct = min(100, max(0, pct))
        lock.unlock()
    }

    /// 取消：静默停止，不触发 onFinish。
    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        timer?.cancel()
    }

    /// 启动：先异步读一次真实亮度做起点（顺带拿 max）；读失败 = 显示器不应答，
    /// 退化为直接写目标（可靠性优先于动画）。
    func start() {
        Self.chaseQueue.async { [weak self] in
            guard let self, !self.isCancelled() else { return }
            let target = self.currentTarget()
            if self.isVirtual {
                // 软件亮度（CoreDisplay）读不到精确实际值，动画无基准，直接写目标。
                self.actualDDCPct = target
                let result = HADisplayBridge.setSoftwareBrightness(
                    Float(target) / 100.0, on: self.display.id)
                Diag.log("MQTT 亮度(软件) \(self.display.name)：直接写 \(target)% 结果=\(result)")
                self.fireOnMain(.finish(ddcPct: target, max: 0))
                return
            }
            if case .success(let v) = DDCController.shared.readVCP(VCPCode.luminance, on: self.display.id),
               v.max > 0 {
                self.maxVal = v.max
                self.actualDDCPct = Int(round(Double(v.current) * 100.0 / Double(v.max)))
                Diag.log("MQTT 亮度动画 \(self.display.name) START：实际=\(self.actualDDCPct)% → 目标 \(target)%")
                self.runTicks()
            } else {
                let result = DDCController.shared.writeVCPOnly(VCPCode.luminance, value: target, on: self.display.id)
                Diag.log("MQTT 亮度 \(self.display.name)：读不到实际值，退化为直接写 value=\(target) 结果=\(result)")
                // 读不到 max，按 0~100 满量程登记，至少别让键盘的档位缓存停在旧值。
                if case .success = result {
                    NativeLevel.brightness.adoptExternalWrite(ddcValue: target, max: 100, on: self.display)
                }
                self.fireOnMain(.finish(ddcPct: target, max: 0))
            }
        }
    }

    // MARK: 追赶（chaseQueue）

    private func runTicks() {
        let t = DispatchSource.makeTimerSource(queue: Self.chaseQueue)
        t.schedule(deadline: .now() + .milliseconds(tickMs), repeating: .milliseconds(tickMs))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        guard !isCancelled() else { return }
        let target = currentTarget()
        let delta = target - actualDDCPct
        guard delta != 0 else { finish(); return }
        let step = min(abs(delta), max(1, abs(delta) / frameDivisor))
        actualDDCPct += delta > 0 ? step : -step
        writeCurrent()
        Diag.log("MQTT 亮度动画 \(display.name)：帧 实际=\(actualDDCPct)% → 目标 \(target)%")
        if actualDDCPct == target { finish() }
    }

    private func writeCurrent() {
        if isVirtual {
            _ = HADisplayBridge.setSoftwareBrightness(Float(actualDDCPct) / 100.0, on: display.id)
            return
        }
        let m = max(maxVal, 100)
        let value = Int(round(Double(actualDDCPct) * Double(m) / 100.0))
        if case .success = DDCController.shared.writeVCPOnly(VCPCode.luminance, value: value, on: display.id) {
            // 每写成功一帧就把真实值登记回 NativeLevel 缓存。桥绕开 NativeLevel 直接写 DDC，
            // 不登记的话键盘按键会拿过期档位算目标：家庭 App 调到 0 后按 + 一个字节都不写
            // （目标 16 档 = 100，正好等于缓存的实际值，追赶循环判「已到位」），按 − 则从
            // 缓存的实际值 100 往 15 档 = 91 追 → 亮度从 0 猛跳到 91（2026-12-08 用户实测）。
            NativeLevel.brightness.adoptExternalWrite(ddcValue: value, max: m, on: display)
        }
    }

    private func finish() {
        timer?.cancel()
        timer = nil
        Diag.log("MQTT 亮度动画 \(display.name) DONE：实际=\(actualDDCPct)%")
        fireOnMain(.finish(ddcPct: actualDDCPct, max: maxVal))
    }

    // MARK: 线程安全的小工具

    private func currentTarget() -> Int {
        lock.lock(); defer { lock.unlock() }
        return targetDDCPct
    }

    private func isCancelled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private enum Event {
        case finish(ddcPct: Int, max: Int)
    }

    private func fireOnMain(_ e: Event) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if case .finish(let d, let m) = e { self.onFinish?(d, m) }
        }
    }
}
