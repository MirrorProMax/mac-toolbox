import CoreGraphics
import Foundation
import AppKit
import Darwin

/// #02-5 接入 Home Assistant：Home Assistant ↔ 工具箱的 MQTT 桥。
///
/// 链路：Siri(HomePod) → Apple 家庭 App → HA（HomeKit Bridge 集成）→ MQTT broker → 本桥 → 本机执行。
/// HomePod 不需要直接连显示器：命令始终落在 Mac 上，显示器跟着 Mac 联动。
/// 同一台设备（MQTT Discovery 的 device 一致）自动注册三个控制点：
/// - `light.显示器亮度`（brightness 滑条 → 全部显示器）：**亮度联动所有显示器**，
///   家庭 App 0~100 直接对应每台显示器的映射下限~100（下限按显示器单独配置，
///   如 mi monitor 0、iPad 扩展屏 20 —— 家庭调到 0 时 mi 到 0、iPad 到 20）。
///   **平滑变化**：每台屏一个 BrightnessChaser（「目标 + 实际」逐帧逼近，120ms/帧，
///   大距离 6 帧走完）；拖滑条连发命令只更新目标不重启动画，键盘手动调光会取消追赶。
///   0 = 各屏最暗（不再息屏，息屏由下面的开关承担）；从 0 调到 1~100 = 唤醒一次后写亮度。
///   DDC 外接屏走 0x10，iPad Sidecar 等无 DDC 的虚拟屏走 CoreDisplay 软件调光。
/// - `light.显示器音量`（brightness 滑条 → **Mac 当前音频输出设备的系统音量**；
///   扬声器 / HomePod / 耳机等，随 Mac 默认输出切换自动跟随；**HA 的 number 域进不了
///   HomeKit 桥，light 亮度滑条是家庭 App 里唯一能出现滑条的形态**）
/// - `switch.显示器熄屏`（ON = 亮屏 / OFF = 息屏，独立实体；因 HomeKit 桥限制，
///   家庭 App 中三个实体仍以三个设备的形式出现）
///
/// 音量开关语义：OFF = 该通道写 0，ON = 恢复上次非零值。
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
            self, selector: #selector(systemVolumeDidChange(_:)),
            name: .toolboxSystemVolumeDidChange, object: nil)
    }

    // MARK: - 主题约定

    private let base = "mactoolbox/display"
    private var t: (avail: String, brightCmd: String, brightSet: String, brightState: String,
                    brightBrightCmd: String, brightBrightState: String,
                    volCmd: String, volSet: String, volState: String,
                    volBrightCmd: String, volBrightState: String,
                    sleepCmd: String, sleepState: String) {
        (
            "\(base)/availability",
            "\(base)/brightness/command", "\(base)/brightness/set",
            "\(base)/brightness/state", "\(base)/brightness/brightness_command",
            "\(base)/brightness/brightness_state",
            "\(base)/volume/command", "\(base)/volume/set",
            "\(base)/volume/state", "\(base)/volume/brightness_command",
            "\(base)/volume/brightness_state",
            "\(base)/sleep/command", "\(base)/sleep/state"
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
    /// 熄屏开关状态去重（true = 亮屏）。
    private var lastPublishedSleep: Bool?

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
            t.sleepCmd,
        ])
        client.connect()
        // 监听系统默认输出音量变化（键盘 / 控制中心 / AirPlay），同步家庭 App 滑条。
        SystemVolumeController.shared.start()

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
        lastPublishedSleep = nil
        // 先发 offline 再断开，让 HA 侧实体立刻显示不可用。
        client?.publish(topic: t.avail, payload: "offline", retain: true)
        client?.disconnect()
        client = nil
        SystemVolumeController.shared.stop()
        DisplayWake.setPreventSleep(false)
    }

    /// 手动唤醒（菜单入口 / HA 熄屏开关 ON）。与亮度滑条 0→非零 等价，同步 HA 状态。
    func wakeNow() {
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        isAsleep = false
        DisplayWake.wakeDisplay()
        publishBrightnessState(lastBrightness)
        publishSleepState(true)
    }

    /// 手动息屏（菜单入口 / HA 熄屏开关 OFF）。与亮度滑条归零等价，同步 HA 状态。
    func sleepNow() {
        pendingBrightnessWrite?.cancel()
        pendingBrightnessWrite = nil
        cancelAllChasers()
        isAsleep = true
        DisplayWake.sleepDisplay()
        publishBrightnessState(0)
        publishSleepState(false)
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

    /// 本机键盘 / 百分比接口改了实际亮度：同步给 HA，家庭 App 滑条才会跟着动。
    /// 音量实体的目标已是系统输出音量，由 `.toolboxSystemVolumeDidChange` 单独同步；
    /// 显示器 DDC 音量的本机变化不再上报（与 HA 音量口径无关）。
    /// 桥自己下发命令走 DDCController、不经过 NativeLevel，因此不会形成回环。
    @objc private func nativeLevelDidChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.handleNativeLevel(note) }
    }

    /// 系统默认输出音量变化（键盘 / 控制中心 / AirPlay 等任何来源）：防抖后同步家庭滑条。
    @objc private func systemVolumeDidChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, Preferences.haEnabled, self.client != nil else { return }
            guard let p = note.userInfo?["percent"] as? Int else { return }
            self.localLevelDebounce[.volume]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.client != nil, Preferences.haEnabled else { return }
                self.lastVolume = max(1, p)   // 0 = 静音/归零，不覆盖唤醒记忆值
                self.publishVolumeState(p)
                self.localLevelDebounce[.volume] = nil
            }
            self.localLevelDebounce[.volume] = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(self.localLevelDebounceMs), execute: work)
        }
    }

    private func handleNativeLevel(_ note: Notification) {
        guard Preferences.haEnabled, client != nil,
              let info = note.userInfo,
              let channelRaw = info[NativeLevelNotification.channel] as? String,
              let channel = LevelChannel(rawValue: channelRaw),
              let stableKey = info[NativeLevelNotification.stableKey] as? String,
              let percent = info[NativeLevelNotification.percent] as? Int else { return }
        // 音量已改口径为系统输出音量，见 systemVolumeDidChange；这里只处理亮度。
        guard channel == .brightness else { return }
        // 只同步参考屏（第一台 DDC 屏）的调光：键盘/百分比调光只作用于光标屏，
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

    /// 家庭 App 百分比 → 该屏目标 DDC 百分比：`min + p·(max-min)/100`。
    /// 家庭 0 → min（最低亮度）；家庭 100 → max（最高亮度）。
    static func ddcPercent(fromHAPercent p: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        return Int(round(Double(lo) + Double(min(100, max(0, p))) * Double(hi - lo) / 100.0))
    }

    /// 该屏 DDC 百分比 → 家庭 App 百分比（反算，用于状态上报）：`(d-min)·100/(max-min)`。
    static func haPercent(fromDDCPercent d: Int, minLevel m: Int, maxLevel M: Int) -> Int {
        let lo = min(m, M), hi = max(m, M)
        guard hi > lo else { return d >= hi ? 100 : 0 }
        let v = Int(round(Double(min(hi, max(lo, d)) - lo) * 100.0 / Double(hi - lo)))
        return min(100, max(0, v))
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
            "name": "Mac 显示器",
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
        // 熄屏开关：与亮度/音量共用 device（HA 内同一设备的多个组件）。
        // 独立实体承担睡眠/唤醒；亮度滑条 0 只是最暗，不再兼任息屏。
        let sleepConfig: [String: Any] = [
            "name": "显示器熄屏",
            "unique_id": "mactoolbox_\(uid)_sleep",
            "command_topic": t.sleepCmd,
            "state_topic": t.sleepState,
            "payload_on": "ON",
            "payload_off": "OFF",
            "optimistic": false,
            "availability_topic": t.avail,
            "device": device,
        ]
        client?.publish(topic: "homeassistant/switch/mac_display_sleep/config",
                        payload: toJSON(sleepConfig), retain: true)
        // 电源开关已并入亮度滑条：发空配置清理 HA 里旧的独立开关实体。
        for old in ["homeassistant/switch/mac_display_power/config",
                    "homeassistant/switch/mac_display_wake/config"] {
            client?.publish(topic: old, payload: "", retain: true)
        }
    }

    private func publishStates() {
        isAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        publishSleepState(!isAsleep)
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
        // 音量 = Mac 当前音频输出设备的系统音量（随默认输出切换自动跟随）。
        if let p = SystemVolumeController.shared.volumePercent() {
            lastVolume = max(1, p)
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

    /// 熄屏开关状态上报：on = 亮屏。
    private func publishSleepState(_ on: Bool) {
        guard lastPublishedSleep != on else { return }
        lastPublishedSleep = on
        client?.publish(topic: t.sleepState, payload: on ? "ON" : "OFF", retain: true)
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
        case t.sleepCmd:
            // 熄屏开关：ON = 亮屏，OFF = 息屏（与菜单入口 wakeNow/sleepNow 同一条路径）。
            if s == "ON" { wakeNow() }
            else if s == "OFF" { sleepNow() }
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
                // 先把目标亮度报给 HA，滑条立刻响应；DDC 等显示器恢复应答后再开始追赶。
                // publishProgress=false：目标值已先行上报，中间帧会让滑条回跳，只报最终值。
                publishBrightnessState(p)
                let work = DispatchWorkItem { [weak self] in
                    self?.startBrightnessChase(percent: p, publishProgress: false)
                }
                pendingBrightnessWrite = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
                return
            }
        }
        writeChannelDDC(channel, percent: p, publishState: true)
    }

    /// 真正执行命令并按需回报状态。percent 0~100。
    /// 亮度 = 全部显示器平滑追赶（每台按自己的映射上下限换算）；
    /// 音量 = Mac 当前音频输出设备的系统音量（SystemVolumeController）。
    private func writeChannelDDC(_ channel: LevelChannel, percent p: Int, publishState: Bool) {
        if channel == .brightness {
            // 平滑追赶：进度（含最终值）由追赶器逐帧上报，这里不立即发目标值，
            // 否则家庭 App 滑条会先跳到目标再回跳追帧。publishState 即 publishProgress
            //（唤醒路径传 false 的语义一致：不报中间帧）。
            startBrightnessChase(percent: p, publishProgress: publishState)
            if p > 0 { lastBrightness = p }
            return
        }

        // 音量：写系统默认输出设备。设备不暴露音量（部分 HDMI 显示器音频）时写失败，
        // 不回报状态，家庭滑条保持原值（optimistic=false 会弹回）。
        let ok = SystemVolumeController.shared.setVolumePercent(p)
        Diag.log("MQTT 音量 写系统输出：p=\(p) 结果=\(ok ? "success" : "fail（设备无音量控制）")")
        guard ok else { return }
        if p > 0 { lastVolume = p }
        publishVolumeState(p)
    }

    /// 家庭亮度命令 → 全部**跟随联动**的显示器平滑追赶（「目标 + 实际」，FrameChaser 同款思路）。
    /// 已在追赶的屏只更新目标（拖滑条连发命令不重启动画）。
    /// publishProgress=false 用于唤醒路径：目标值已先行上报，不再发中间帧。
    private func startBrightnessChase(percent p: Int, publishProgress: Bool) {
        let targets = Self.brightnessTargets().filter {
            Preferences.haBrightnessFollow(for: $0.stableKey)
        }
        // 清掉已不在目标列表里的追赶器（屏被拔掉 / 取消勾选联动）。
        let validKeys = Set(targets.map { $0.stableKey })
        for key in chasers.keys where !validKeys.contains(key) {
            chasers.removeValue(forKey: key)?.cancel()
        }
        guard !targets.isEmpty else {
            publishBrightnessState(p)
            return
        }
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
            chaser.publishesProgress = publishProgress
            chaser.onProgress = { [weak self, weak chaser] ddcPct, max in
                self?.handleChaseEvent(display: display, chaser: chaser,
                                       finished: false, ddcPct: ddcPct, max: max)
            }
            chaser.onFinish = { [weak self, weak chaser] ddcPct, max in
                self?.handleChaseEvent(display: display, chaser: chaser,
                                       finished: true, ddcPct: ddcPct, max: max)
            }
            chasers[display.stableKey] = chaser
            chaser.start()
        }
    }

    /// 追赶器事件（主线程）：缓存 max；参考屏的进度换算成家庭滑条口径上报，
    /// 其它屏的追赶不上报，避免滑条口径抖动。
    private func handleChaseEvent(display: DisplayDevice, chaser: BrightnessChaser?,
                                  finished: Bool, ddcPct: Int, max: Int) {
        if max > 0 { brightnessMaxByDisplay[display.stableKey] = max }
        if finished { chasers[display.stableKey] = nil }
        guard let ref = Self.referenceDisplay(), ref.stableKey == display.stableKey else { return }
        if !finished && !(chaser?.publishesProgress ?? true) { return }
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
/// - 状态变更全部在串行 chaseQueue 上执行；retarget/cancel 可从主线程调用（加锁保护）。
final class BrightnessChaser {
    /// 进度回调（主线程）：ddcPct = 当前模型百分比，max = 该屏 DDC 最大值（0 = 未读到）。
    var onProgress: ((_ ddcPct: Int, _ max: Int) -> Void)?
    /// 到达目标回调（主线程）。cancel 不触发。
    var onFinish: ((_ ddcPct: Int, _ max: Int) -> Void)?
    /// 是否上报中间帧。唤醒路径已先把目标值发给家庭 App（滑条立即响应），
    /// 中间帧会让滑条先回跳再追上来，所以唤醒路径关掉；onFinish 永远上报最终值。
    var publishesProgress = true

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
        if publishesProgress { fireOnMain(.progress(ddcPct: actualDDCPct, max: maxVal)) }
        if actualDDCPct == target { finish() }
    }

    private func writeCurrent() {
        if isVirtual {
            _ = HADisplayBridge.setSoftwareBrightness(Float(actualDDCPct) / 100.0, on: display.id)
            return
        }
        let value = Int(round(Double(actualDDCPct) * Double(max(maxVal, 100)) / 100.0))
        _ = DDCController.shared.writeVCPOnly(VCPCode.luminance, value: value, on: display.id)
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
        case progress(ddcPct: Int, max: Int)
        case finish(ddcPct: Int, max: Int)
    }

    private func fireOnMain(_ e: Event) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch e {
            case .progress(let d, let m): self.onProgress?(d, m)
            case .finish(let d, let m): self.onFinish?(d, m)
            }
        }
    }
}
