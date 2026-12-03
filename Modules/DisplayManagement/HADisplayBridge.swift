import CoreGraphics
import Foundation
import AppKit
import Darwin

/// #02-5 接入 Home Assistant：Home Assistant ↔ 工具箱的 MQTT 桥。
///
/// 链路：Siri(HomePod) → Apple 家庭 App → HA（HomeKit Bridge 集成）→ MQTT broker → 本桥 → 本机执行。
/// HomePod 不需要直接连显示器：命令始终落在 Mac 上，显示器跟着 Mac 联动。
/// 同一台设备（MQTT Discovery 的 device 一致）自动注册两个控制点：
/// - `light.显示器亮度`（brightness 滑条 → 全部显示器）：**亮度联动所有显示器**，
///   家庭 App 0~100 直接对应每台显示器的映射下限~100（下限按显示器单独配置，
///   如 mi monitor 0、iPad 扩展屏 20 —— 家庭调到 0 时 mi 到 0、iPad 到 20）。
///   0 = 各屏最暗（不再息屏）；从 0 调到 1~100 = 唤醒一次（Mac 注入用户活动）后写亮度。
///   DDC 外接屏走 0x10，iPad Sidecar 等无 DDC 的虚拟屏走 CoreDisplay 软件调光。
/// - `light.显示器音量`（brightness 滑条 → DDC 0x62，单台；**HA 的 number 域进不了
///   HomeKit 桥，light 亮度滑条是家庭 App 里唯一能出现滑条的形态**）
///
/// 开关（ON/OFF）语义：亮度 OFF/0 = 各屏最暗，ON = 唤醒并恢复上次非零亮度；
/// 音量 OFF = 该通道写 0，ON = 恢复上次非零值。手动息屏保留在菜单入口（sleepNow）。
final class HADisplayBridge {
    static let shared = HADisplayBridge()

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(configChanged),
            name: .toolboxHADisplayDidChange, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(nativeLevelDidChange(_:)),
            name: .toolboxNativeLevelDidChange, object: nil)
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
    /// 音量通道 DDC 最大值缓存（单台）。
    private var volumeMax: Int?
    /// 亮度滑条 0 对应的「已息屏」状态。仅主线程访问（MQTT 回调统一切主线程）。
    private var isAsleep = false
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
    /// 桥自己下发命令时走 DDCController、不经过 NativeLevel，因此不会形成回环。
    @objc private func nativeLevelDidChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.handleNativeLevel(note) }
    }

    private func handleNativeLevel(_ note: Notification) {
        guard Preferences.haEnabled, client != nil,
              let info = note.userInfo,
              let channelRaw = info[NativeLevelNotification.channel] as? String,
              let channel = LevelChannel(rawValue: channelRaw),
              let stableKey = info[NativeLevelNotification.stableKey] as? String,
              let percent = info[NativeLevelNotification.percent] as? Int else { return }
        // 只同步参考屏（第一台 DDC 屏）的调光：键盘/百分比调光只作用于光标屏，
        // 其它屏的调光不应污染家庭 App 的滑条。
        guard let ref = Self.referenceDisplay(), ref.stableKey == stableKey else { return }
        // 本地能把亮度写进去说明显示器已在工作，清掉可能过期的睡眠标记。
        if channel == .brightness && isAsleep && percent > 0 { isAsleep = false }

        localLevelDebounce[channel]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.client != nil, Preferences.haEnabled else { return }
            switch channel {
            case .brightness:
                // DDC 百分比 → 家庭滑条百分比（按该屏映射下限反算），保持两端口径一致。
                let haP = Self.haPercent(fromDDCPercent: percent,
                                         minLevel: Preferences.haBrightnessMin(for: stableKey))
                self.lastBrightness = max(1, haP)   // 0 只表示全暗，不覆盖唤醒记忆值
                self.publishBrightnessState(haP)
            case .volume:
                self.lastVolume = max(1, percent)
                self.publishVolumeState(percent)
            }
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

    /// 音量通道目标显示器（单台）：配置的 stableKey 优先，否则第一台 DDC 屏。
    private func targetDisplay() -> DisplayDevice? {
        let all = Self.ddcDisplays()
        guard !all.isEmpty else { return nil }
        let key = Preferences.haTargetDisplay
        if !key.isEmpty, let d = all.first(where: { $0.stableKey == key }) { return d }
        return all.first
    }

    // MARK: - 亮度目标显示器与映射

    /// 虚拟外接屏（iPad Sidecar / AirPlay 扩展）stableKey 前缀。这些屏没有 DDC/CI，
    /// 亮度走 CoreDisplay 软件调光（写入的是系统用户亮度，不是背光硬件值）。
    private static let virtualKeyPrefix = "V-"

    /// 亮度联动目标 = 全部显示器：DDC 外接屏 + 无 DDC 的虚拟外接屏（iPad Sidecar 等）。
    /// 内建屏不参与（亮度跟随 Mac 自身电源策略）。
    static func brightnessTargets() -> [DisplayDevice] {
        var targets = ddcDisplays()
        let knownIDs = Set(targets.map { $0.id })
        var online: [CGDirectDisplayID] = []
        var count: UInt32 = 0
        CGGetOnlineDisplayList(32, &online, &count)
        for id in online.prefix(Int(count)) where CGDisplayIsBuiltin(id) == 0 && !knownIDs.contains(id) {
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
                stableKey: String(format: "\(virtualKeyPrefix)%04X-%08X", vendor, serial),
                avService: NSNull() as CFTypeRef,
                chip: 0))
        }
        return targets
    }

    private static func ddcDisplays() -> [DisplayDevice] {
        DDCController.shared.externalDisplays()
    }

    static func isVirtualDisplay(_ d: DisplayDevice) -> Bool {
        d.stableKey.hasPrefix(virtualKeyPrefix)
    }

    /// 家庭 App 百分比 → 该屏目标 DDC 百分比：`min + p·(100-min)/100`。
    /// 家庭 0 → min；家庭 100 → 100。
    static func ddcPercent(fromHAPercent p: Int, minLevel m: Int) -> Int {
        Int(round(Double(m) + Double(min(100, max(0, p))) * Double(100 - m) / 100.0))
    }

    /// 该屏 DDC 百分比 → 家庭 App 百分比（反算，用于状态上报）：`(ddc-min)·100/(100-min)`。
    static func haPercent(fromDDCPercent d: Int, minLevel m: Int) -> Int {
        guard m < 100 else { return d >= 100 ? 100 : 0 }
        let v = Int(round(Double(min(100, max(0, d)) - m) * 100.0 / Double(100 - m)))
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

    /// 写虚拟屏用户亮度（0~1）。返回描述性结果码（日志用）。
    private static func setSoftwareBrightness(_ value: Float, on id: CGDirectDisplayID) -> String {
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
        // 电源开关已并入亮度滑条：发空配置清理 HA 里旧的独立开关实体。
        for old in ["homeassistant/switch/mac_display_power/config",
                    "homeassistant/switch/mac_display_wake/config"] {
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
                                   minLevel: Preferences.haBrightnessMin(for: ref.stableKey))
            lastBrightness = max(1, p)          // 0 = 全暗，不作为「当前值」记忆
            publishBrightnessState(p)
        }
        if let display = targetDisplay(),
           case .success(let v) = DDCController.shared.readVCP(VCPCode.volume, on: display.id) {
            volumeMax = v.max
            let p = v.max > 0 ? Int(round(Double(v.current) * 100.0 / Double(v.max))) : 0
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
                // 先把目标亮度报给 HA，滑条立刻响应；DDC 等显示器恢复应答后再写。
                publishBrightnessState(p)
                let work = DispatchWorkItem { [weak self] in
                    self?.writeChannelDDC(.brightness, percent: p, publishState: false)
                }
                pendingBrightnessWrite = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
                return
            }
        }
        writeChannelDDC(channel, percent: p, publishState: true)
    }

    /// 真正写 DDC 并按需回报状态。percent 0~100。
    /// 亮度 = 遍历**全部**显示器逐台写入（每台按自己的映射下限换算）；
    /// 音量 = 单台（targetDisplay）。
    private func writeChannelDDC(_ channel: LevelChannel, percent p: Int, publishState: Bool) {
        if channel == .brightness {
            writeBrightnessAll(percent: p)
            if p > 0 { lastBrightness = p }
            guard publishState else { return }
            publishBrightnessState(p)
            return
        }

        guard let display = targetDisplay() else { return }
        let code = channel.vcpCode
        // 读取最大值（首次或未缓存时）；读失败就按 100 兜底，写入仍可进行。
        var maxVal = volumeMax ?? 0
        if maxVal == 0 {
            if case .success(let v) = DDCController.shared.readVCP(code, on: display.id), v.max > 0 {
                maxVal = v.max
            } else {
                maxVal = 100
            }
            volumeMax = maxVal
        }
        let value = Int(round(Double(p) * Double(maxVal) / 100.0))
        let result = DDCController.shared.writeVCPOnly(code, value: value, on: display.id)
        Diag.log("MQTT \(channel.rawValue) 写 DDC：p=\(p) max=\(maxVal) value=\(value) 结果=\(result)")
        if p > 0 { lastVolume = p }
        guard publishState else { return }
        publishVolumeState(p)
    }

    /// 亮度写全部**跟随联动**的显示器（设置面板未勾选的屏完全不参与）：
    /// 家庭 App 百分比 → 每台 `min + p·(100-min)/100` →
    /// DDC 屏乘各自 max 写 0x10；虚拟屏（iPad Sidecar 等）写 CoreDisplay 用户亮度。
    private func writeBrightnessAll(percent p: Int) {
        let targets = Self.brightnessTargets().filter {
            Preferences.haBrightnessFollow(for: $0.stableKey)
        }
        for display in targets {
            let minLevel = Preferences.haBrightnessMin(for: display.stableKey)
            let ddcPct = Self.ddcPercent(fromHAPercent: p, minLevel: minLevel)
            if Self.isVirtualDisplay(display) {
                let result = Self.setSoftwareBrightness(Float(ddcPct) / 100.0, on: display.id)
                Diag.log("MQTT 亮度(软件) \(display.name)：p=\(p) min=\(minLevel) value=\(ddcPct)% 结果=\(result)")
                continue
            }
            var maxVal = brightnessMaxByDisplay[display.stableKey] ?? 0
            if maxVal == 0 {
                if case .success(let v) = DDCController.shared.readVCP(VCPCode.luminance, on: display.id), v.max > 0 {
                    maxVal = v.max
                    brightnessMaxByDisplay[display.stableKey] = maxVal
                } else {
                    maxVal = 100
                }
            }
            let value = Int(round(Double(ddcPct) * Double(maxVal) / 100.0))
            let result = DDCController.shared.writeVCPOnly(VCPCode.luminance, value: value, on: display.id)
            Diag.log("MQTT 亮度 \(display.name)：p=\(p) min=\(minLevel) ddcPct=\(ddcPct) max=\(maxVal) value=\(value) 结果=\(result)")
        }
    }

    // MARK: - 工具

    private func toJSON(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}
