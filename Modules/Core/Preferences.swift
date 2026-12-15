import Foundation
import AppKit
import CoreGraphics

/// 集中管理 UserDefaults 的键与默认值。
enum Preferences {
    /// 台前调度开启时，窗口左右各预留的宽度（整数，默认 245，允许 0）。
    /// 单位是 macOS 的「点」(pt)＝逻辑分辨率，不是物理像素；Retina 屏 1 点 = 2 物理像素。
    static let marginKey = "stageManagerMargin"

    /// 「左右预留」的默认值（逻辑分辨率 / 点）。设置页初值与读取回落共用，避免两处漂移。
    static let marginDefault = 245
    /// 「台前调度检测」开关（默认开启）：开 → 按系统台前调度状态决定是否预留；关 → 一律不预留。
    static let stageManagerDetectKey = "stageManagerDetectEnabled"
    /// 复位窗口开关（决定菜单栏是否显示独立复位按钮）。
    static let windowResetKey = "windowReset"
    /// 自适应居中开关（常驻监听窗口激活 / 跨屏 / 拖动 / 拉伸）。
    static let adaptiveCenterKey = "adaptiveCenter"
    /// 窄窗口模式的宽度取值方式（见 `NarrowWidthSource`）。
    static let narrowWidthSourceKey = "narrowWidthSource"
    /// 宽模式的最小宽度（整数，逻辑分辨率 / 点，默认 1710；0 = 不启用保底）。
    static let minimumWidthKey = "minimumWidth"
    /// 竖屏自适应开关。
    static let portraitAdaptiveKey = "portraitAdaptive"
    /// 亮度控制（#02-1）开关：决定亮度键接管与亮度菜单项是否生效。
    static let brightnessEnabledKey = "brightnessEnabled"
    /// 亮度 OSD（#02-1）：调节亮度时在目标显示器上短暂显示百分比浮层，默认开启。
    static let brightnessOSDEnabledKey = "brightnessOSDEnabled"
    /// 音量控制（#02-2）开关：决定音量 / 静音键接管与音量菜单项是否生效。
    static let volumeEnabledKey = "volumeEnabled"
    /// 音量 OSD（#02-2）：调节音量时在目标显示器上短暂显示百分比浮层，默认开启。
    static let volumeOSDEnabledKey = "volumeOSDEnabled"
    /// 推出键自定义（#06）开关：决定是否监听 K380 等外接键盘的推出键。
    static let ejectLockEnabledKey = "ejectLockEnabled"
    /// 推出键时长阈值（毫秒，默认 500，范围 200~10000）：长按锁屏的触发时长，
    /// 单击打开 App 模式下用它区分「短按」与「长按」，两种模式共用这一阈值。
    static let ejectLockHoldKey = "ejectLockHoldMs"
    /// 推出键动作：0 = 长按锁屏，1 = 单击打开应用。新增键，不影响旧设置。
    static let ejectActionModeKey = "ejectActionMode"
    /// 单击要打开的应用路径。新增键，默认 Siri。
    static let ejectLaunchAppPathKey = "ejectLaunchAppPath"
    // MARK: 系统监控（#07）：四个菜单栏圆环图标各自独立开关，默认全开。
    /// #07-1 CPU 占用率图标。
    static let systemMonitorCPUKey = "systemMonitorCPU"
    static let systemMonitorCPUDefault = true
    /// #07-2 GPU 占用率图标。
    static let systemMonitorGPUKey = "systemMonitorGPU"
    static let systemMonitorGPUDefault = true
    /// #07-2 GPU 显示值取最近几次采样的平均（5 秒采样一次，3 次≈15 秒）。
    static let systemMonitorGPUAverageKey = "systemMonitorGPUAverage"
    static let systemMonitorGPUAverageDefault = 3
    /// #07-3 内存压力图标。
    static let systemMonitorRAMKey = "systemMonitorRAM"
    static let systemMonitorRAMDefault = true
    /// #07-4 芯片温度图标（最高温 / 最低温）。
    static let systemMonitorTempKey = "systemMonitorTemp"
    static let systemMonitorTempDefault = true
    // MARK: 接入 Home Assistant（#02-3）
    /// #02-3 接入 Home Assistant 总开关：决定 MQTT 桥、Discovery 注册与命令监听是否运行。
    static let haEnabledKey = "haDisplayEnabled"
    /// MQTT broker 地址 / 端口（默认 1883，范围 1~65535）。
    static let haHostKey = "haBrokerHost"
    static let haPortKey = "haBrokerPort"
    /// broker 账号（可为空 = 匿名连接）。
    static let haUsernameKey = "haBrokerUsername"
    static let haPasswordKey = "haBrokerPassword"
    /// 目标显示器稳定键（EDID vendor-serial）；空 = 第一台外接显示器。
    static let haTargetDisplayKey = "haTargetDisplayKey"
    /// 桥运行时阻止 Mac 空闲睡眠（默认开）：息屏后 HA 命令仍能送达。
    static let haKeepAwakeKey = "haKeepMacAwake"
    /// 显示器名缓存（stableKey → 最近一次在线时的名字）：断开后设置列表仍显示该屏。
    static let haDisplayNamesKey = "haDisplayNames"
    /// #02-4 解锁自动 Sidecar（默认开）：解锁 / 唤醒且无外接显示器时自动连 iPad。
    static let sidecarAutoConnectEnabledKey = "sidecarAutoConnectEnabled"
    /// HA 里出现的设备名（MQTT Discovery device.name）；空/未设 = 默认「显示器」。
    static let haDeviceNameKey = "haDeviceName"
    /// 平滑变化开关（#01-2 窗口动画 / #02-1 亮度渐变共用）。
    static let smoothAnimationKey = "smoothAnimation"
    /// #01-2 平滑变换的每帧步长（单位 pt）：语义 = **每条边缘**每帧移动的距离（用户约定），
    /// 宽度变化平摊到两条边，宽度总变化为 2×步长/帧（chase 内部 ×2）。
    /// 追上即停。默认 100，范围 0~100（越界回落 100）。与 #02-1 亮度无关（亮度按 DDC 单位追赶）。
    /// ⚠️ 持久层键名保留历史写法 "…Px"：改字符串会让用户已保存的设置全部丢失。
    static let animationStepPtKey = "animationStepPx"
    /// #01-1 离散居中（首次激活/跨屏/磁吸）的每帧步长（单位 pt）。与 #01-2 的步长完全独立，
    /// 默认 100（居中要快，1pt 会拖半天）。范围 0~1000（0 = 瞬移），越界回落 100。不作用于拖动跟手补偿。
    /// ⚠️ 同上，键名保留历史写法。
    static let adaptiveCenterStepPtKey = "adaptiveCenterStepPx"
    /// #01-1 离散居中的「居中动画」开关（默认开）：关闭后离散居中直接瞬移到目标，
    /// 不启动 PositionChaser（#01-1 其余功能不受影响）。
    static let adaptiveCenterAnimationKey = "adaptiveCenterAnimation"
    /// 触控板反馈强度档位（见 `HapticStrength`）。
    static let hapticStrengthKey = "hapticStrength"
    /// 「忽略自适应居中的窗口面积」阈值（宽×高，逻辑分辨率² / 点²；0 = 不启用该规则）。
    static let ignoreAdaptiveCenterAreaKey = "ignoreAdaptiveCenterArea"
    /// 「忽略复位的窗口面积」阈值（宽×高，逻辑分辨率² / 点²；0 = 不启用该规则）。
    /// 只约束自动复位（#01-3 激活对齐）；手动点复位按钮（#01-2）不看此阈值。
    static let ignoreResetAreaKey = "ignoreResetArea"
    /// 旧版单一「最小窗口面积」键：仅用于启动时把已有设置迁移到上面两个新键，值保持不变。
    static let legacyMinimumWindowAreaKey = "minimumWindowArea"
    /// 「吸附率」：中心磁吸范围占屏幕可见区宽 / 高的百分比（整数，默认 8，范围 1~20）。
    static let snapRatioKey = "snapRatioPercent"
    /// 「吸附率」默认值（百分数）。
    static let snapRatioPercentDefault = 8
    /// 「忽略的 App」列表（UserDefaults 里存 `[IgnoredApp]` 的 JSON 数据）。
    static let ignoredAppsKey = "ignoredApps"

    /// 读取左右预留（整数，逻辑分辨率 / 点）；未设置时默认 `marginDefault`，非法值收敛到 0~10000。
    /// 允许 0（用户显式设为 0 就是「不预留」），不再把 0 当成未设置而回落到默认值。
    /// 偏好键已写入时一律尊重用户的值，改默认值不会覆盖已有的显式设置。
    static var margin: CGFloat {
        guard UserDefaults.standard.object(forKey: marginKey) != nil else {
            return CGFloat(marginDefault)
        }
        let v = UserDefaults.standard.integer(forKey: marginKey)
        return CGFloat(min(10000, max(0, v)))
    }

    /// 「台前调度检测」开关（默认开启；键未写入过时按默认处理）。
    static var stageManagerDetectEnabled: Bool {
        guard UserDefaults.standard.object(forKey: stageManagerDetectKey) != nil else {
            return stageManagerDetectDefault
        }
        return UserDefaults.standard.bool(forKey: stageManagerDetectKey)
    }

    /// 本次布局实际预留的左右宽度（逻辑分辨率 / 点，宽模式使用）。
    /// - 开关关闭 → 0（不预留）
    /// - 开关开启 且 系统台前调度开启 → `margin`
    /// - 开关开启 但 系统台前调度关闭 → 0（不预留）
    /// - Note: 竖屏自适应的统一全宽布局由 `WindowManager.targetFrame` 提前接管，完全绕过这里。
    static var effectiveMargin: CGFloat {
        guard stageManagerDetectEnabled else { return 0 }
        guard StageManagerDetector.isEnabled() else { return 0 }
        return margin
    }

    /// 「台前调度检测」开关的默认值（默认开启 = 原来三态里的「自动检测」）。
    static let stageManagerDetectDefault = true

    /// 宽模式「最小宽度」的默认值（逻辑分辨率 / 点）。
    static let minimumWidthDefault = 1710

    /// 读取宽模式的最小宽度（整数，逻辑分辨率 / 点）；未设置时默认 1710，非法值收敛到 0~10000。
    /// - `0` = 不启用保底，完全按「左右预留」计算。
    /// - 这是宽模式宽度的**下限**，逻辑优先级高于「左右预留」：屏幕较小时预留会被压缩。
    /// - 窗口宽度不会超过屏幕可见宽（由 `WindowManager.targetFrame` 再夹一次）。
    static var minimumWidth: CGFloat {
        guard UserDefaults.standard.object(forKey: minimumWidthKey) != nil else {
            return CGFloat(minimumWidthDefault)
        }
        let v = UserDefaults.standard.integer(forKey: minimumWidthKey)
        return CGFloat(min(10000, max(0, v)))
    }

    /// 读取窄窗口模式的宽度取值方式；未设置或非法时默认「屏幕宽度的一半」。
    static var narrowWidthSource: NarrowWidthSource {
        let raw = UserDefaults.standard.integer(forKey: narrowWidthSourceKey)
        return NarrowWidthSource(rawValue: raw) ?? .halfScreenWidth
    }

    /// 复位窗口开关的默认值（默认开启，菜单栏显示独立复位按钮）。
    static let windowResetDefault = true

    /// 复位窗口开关（默认开启）。键未写入过时按默认值处理。
    static var windowReset: Bool {
        guard UserDefaults.standard.object(forKey: windowResetKey) != nil else {
            return windowResetDefault
        }
        return UserDefaults.standard.bool(forKey: windowResetKey)
    }

    static func setWindowReset(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: windowResetKey)
        NotificationCenter.default.post(name: .toolboxWindowResetDidChange, object: nil)
    }

    /// 自适应居中开关的默认值（默认开启）。
    static let adaptiveCenterDefault = true

    /// 自适应居中开关（默认开启；打开时启动常驻窗口监听服务）。
    /// 键未写入过时按默认值处理；用户显式关闭过则保持关闭，不会被重新打开。
    static var adaptiveCenter: Bool {
        guard UserDefaults.standard.object(forKey: adaptiveCenterKey) != nil else {
            return adaptiveCenterDefault
        }
        return UserDefaults.standard.bool(forKey: adaptiveCenterKey)
    }

    /// 供统一 App 菜单栏开关写入；写入后由 `ToolboxAdaptiveCenterDidChange` 通知刷新监听状态。
    static func setAdaptiveCenter(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: adaptiveCenterKey)
    }

    /// 首次启动时把默认值写入 UserDefaults，让偏好状态显式可见（`defaults read` 可查）。
    /// 已设置过（含用户手动关闭）时不做任何改动。
    static func registerAdaptiveCenterDefault() {
        if UserDefaults.standard.object(forKey: adaptiveCenterKey) == nil {
            UserDefaults.standard.set(adaptiveCenterDefault, forKey: adaptiveCenterKey)
        }
    }

    /// 竖屏自适应开关（默认关闭；关闭时一切按原有逻辑计算）。
    static var portraitAdaptive: Bool {
        UserDefaults.standard.bool(forKey: portraitAdaptiveKey)
    }

    /// 亮度控制默认开启；音量控制默认开启。独立按键，互不影响。
    static let brightnessEnabledDefault = true
    static let volumeEnabledDefault = true
    /// 推出键默认开启，时长阈值默认 500 毫秒。
    static let ejectLockEnabledDefault = true
    static let ejectLockHoldDefault = 500
    static let ejectLockHoldMin = 200
    static let ejectLockHoldMax = 10000
    /// 动作模式默认沿用原有行为（长按锁屏）；单击打开的应用默认 Siri。
    static let ejectActionLock = 0
    static let ejectActionLaunchApp = 1
    static let ejectActionModeDefault = ejectActionLock
    static let ejectLaunchAppPathDefault = "/System/Applications/Siri.app"

    /// 亮度控制开关（默认开启）。
    static var brightnessEnabled: Bool {
        guard UserDefaults.standard.object(forKey: brightnessEnabledKey) != nil else {
            return brightnessEnabledDefault
        }
        return UserDefaults.standard.bool(forKey: brightnessEnabledKey)
    }

    /// 音量控制开关（默认开启）。
    static var volumeEnabled: Bool {
        guard UserDefaults.standard.object(forKey: volumeEnabledKey) != nil else {
            return volumeEnabledDefault
        }
        return UserDefaults.standard.bool(forKey: volumeEnabledKey)
    }

    static func setBrightnessEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: brightnessEnabledKey)
        NotificationCenter.default.post(name: .toolboxBrightnessDidChange, object: nil)
    }

    // MARK: - 拖放接收区域（#04）

    /// 拖动文件时是否自动展开「拖入文件区域」（默认开启）。
    /// 关闭后仍可点菜单「#04 · 拖入文件…」或拖到工具箱图标上手动展开。
    static let dropZoneAutoShowKey = "dropZoneAutoShow"
    static let dropZoneAutoShowDefault = true
    static var dropZoneAutoShow: Bool {
        guard UserDefaults.standard.object(forKey: dropZoneAutoShowKey) != nil else {
            return dropZoneAutoShowDefault
        }
        return UserDefaults.standard.bool(forKey: dropZoneAutoShowKey)
    }

    /// 菜单 #04 / 设置面板共用的开关写入。设置面板用 @AppStorage，会自动跟随。
    static func setDropZoneAutoShow(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: dropZoneAutoShowKey)
    }

    /// 文件悬停在投放区上超过该时长（毫秒）后自动关闭投放区。0 = 不自动关闭。
    /// 典型场景：拖动过程中投放区挡住了下方目标，悬停几秒让它自己让开。
    static let dropZoneHoverHideMsKey = "dropZoneHoverHideMs"
    static let dropZoneHoverHideMsDefault = 5000
    static var dropZoneHoverHideMs: Int {
        let value = UserDefaults.standard.object(forKey: dropZoneHoverHideMsKey) as? Int
            ?? dropZoneHoverHideMsDefault
        return min(max(value, 0), 600000)
    }

    static func setVolumeEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: volumeEnabledKey)
        NotificationCenter.default.post(name: .toolboxVolumeDidChange, object: nil)
    }

    /// 亮度 OSD 默认开启。键未写入过时按默认处理；用户显式关掉后保持关闭。
    static let brightnessOSDEnabledDefault = true

    static var brightnessOSDEnabled: Bool {
        guard UserDefaults.standard.object(forKey: brightnessOSDEnabledKey) != nil else {
            return brightnessOSDEnabledDefault
        }
        return UserDefaults.standard.bool(forKey: brightnessOSDEnabledKey)
    }

    /// 设置面板共用的写入口。OSD 每次显示时现读偏好，无需通知运行中组件。
    static func setBrightnessOSDEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: brightnessOSDEnabledKey)
    }

    /// 音量 OSD 默认开启。键未写入过时按默认处理；用户显式关掉后保持关闭。
    static let volumeOSDEnabledDefault = true

    static var volumeOSDEnabled: Bool {
        guard UserDefaults.standard.object(forKey: volumeOSDEnabledKey) != nil else {
            return volumeOSDEnabledDefault
        }
        return UserDefaults.standard.bool(forKey: volumeOSDEnabledKey)
    }

    /// 设置面板共用的写入口。OSD 每次显示时现读偏好，无需通知运行中组件。
    static func setVolumeOSDEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: volumeOSDEnabledKey)
    }

    /// 音量键每次按下调整的 DDC 值（满量程百分比，1~50）。**默认 4%**（2026-12-09 用户要求，1% → 2% → 5% → 4%）。
    /// DDC 硬件最小单位是满量程 1/max（通常 1/100 = 1%）；此值决定每次按键跨多少个单位。
    static let volumeStepPercentKey = "volumeStepPercent"
    static let volumeStepPercentDefault = 4
    static var volumeStepPercent: Int {
        guard UserDefaults.standard.object(forKey: volumeStepPercentKey) != nil else {
            return volumeStepPercentDefault
        }
        let v = UserDefaults.standard.integer(forKey: volumeStepPercentKey)
        return min(50, max(1, v))
    }

    /// 推出键监听开关（默认开启；键未写入时按默认值处理）。
    static var ejectLockEnabled: Bool {
        guard UserDefaults.standard.object(forKey: ejectLockEnabledKey) != nil else {
            return ejectLockEnabledDefault
        }
        return UserDefaults.standard.bool(forKey: ejectLockEnabledKey)
    }

    /// 推出键时长阈值（毫秒）。未写入取默认 500，非法值收敛到 200~10000。
    static var ejectLockHoldMs: Int {
        guard UserDefaults.standard.object(forKey: ejectLockHoldKey) != nil else {
            return ejectLockHoldDefault
        }
        let v = UserDefaults.standard.integer(forKey: ejectLockHoldKey)
        return min(ejectLockHoldMax, max(ejectLockHoldMin, v))
    }

    /// 推出键动作模式。未写入按长按锁屏，非法值同样回落默认。
    static var ejectActionMode: Int {
        guard UserDefaults.standard.object(forKey: ejectActionModeKey) != nil else {
            return ejectActionModeDefault
        }
        let v = UserDefaults.standard.integer(forKey: ejectActionModeKey)
        return v == ejectActionLaunchApp ? v : ejectActionLock
    }

    /// 单击要打开的应用路径。空串视为未设置，回落默认 Siri。
    static var ejectLaunchAppPath: String {
        let value = UserDefaults.standard.string(forKey: ejectLaunchAppPathKey) ?? ""
        return value.isEmpty ? ejectLaunchAppPathDefault : value
    }

    static func setEjectLockEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: ejectLockEnabledKey)
        NotificationCenter.default.post(name: .toolboxEjectLockDidChange, object: nil)
    }

    // MARK: 接入 Home Assistant（#02-3）

    /// #02-3 总开关（默认关闭）。
    static var haEnabled: Bool {
        guard UserDefaults.standard.object(forKey: haEnabledKey) != nil else { return false }
        return UserDefaults.standard.bool(forKey: haEnabledKey)
    }

    /// broker 地址（默认空 = 未配置，桥不启动）。
    static var haHost: String {
        UserDefaults.standard.string(forKey: haHostKey) ?? ""
    }

    /// broker 端口（默认 1883，非法值收敛 1~65535）。
    static var haPort: Int {
        let v = UserDefaults.standard.integer(forKey: haPortKey)
        guard v != 0 else { return 1883 }
        return min(65535, max(1, v))
    }

    /// broker 用户名 / 密码（均可为空 = 匿名）。
    static var haUsername: String { UserDefaults.standard.string(forKey: haUsernameKey) ?? "" }
    static var haPassword: String { UserDefaults.standard.string(forKey: haPasswordKey) ?? "" }

    /// 目标显示器稳定键；空 = 第一台外接显示器。**仅音量通道使用**（亮度已改为全屏联动）。
    static var haTargetDisplay: String {
        UserDefaults.standard.string(forKey: haTargetDisplayKey) ?? ""
    }

    /// 各显示器亮度映射下限（家庭 App 滑条 0 对应的实际亮度百分比）。
    /// JSON dict：stableKey → -100~100。默认 0。
    /// 映射模型（2026-12-07 用户定稿）：最低/最高即「家庭 0 / 100 对应的显示器亮度」，
    /// 中间等比线性；最低可为负，负值段直接落 0（家庭 0 → 0）。
    /// 例：-10 时家庭 0 → 0、家庭 5 → 0、家庭 10 → 1、家庭 100 → 最高。
    static let haBrightnessMinKey = "haBrightnessMinLevels"

    static func haBrightnessMin(for stableKey: String) -> Int {
        guard let dict = UserDefaults.standard.dictionary(forKey: haBrightnessMinKey) as? [String: Int],
              let v = dict[stableKey] else { return 0 }
        return min(100, max(-100, v))
    }

    static func setHABrightnessMin(_ value: Int, for stableKey: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: haBrightnessMinKey) as? [String: Int]) ?? [:]
        let v = min(100, max(-100, value))
        if v == 0 { dict.removeValue(forKey: stableKey) } else { dict[stableKey] = v }
        UserDefaults.standard.set(dict, forKey: haBrightnessMinKey)
    }

    /// 各显示器亮度映射上限（家庭 App 滑条 100 对应的实际亮度百分比）。
    /// JSON dict：stableKey → 1~100。默认 100（家庭 100 → 该屏最亮）。
    /// 例：iPad 扩展屏设 80 —— 家庭调到 100 时它只到 80，避免夜间过亮。
    static let haBrightnessMaxKey = "haBrightnessMaxLevels"

    static func haBrightnessMax(for stableKey: String) -> Int {
        guard let dict = UserDefaults.standard.dictionary(forKey: haBrightnessMaxKey) as? [String: Int],
              let v = dict[stableKey] else { return 100 }
        return min(100, max(1, v))
    }

    static func setHABrightnessMax(_ value: Int, for stableKey: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: haBrightnessMaxKey) as? [String: Int]) ?? [:]
        let v = min(100, max(1, value))
        if v == 100 { dict.removeValue(forKey: stableKey) } else { dict[stableKey] = v }
        UserDefaults.standard.set(dict, forKey: haBrightnessMaxKey)
    }

    /// 各显示器是否跟随家庭 App 亮度联动。JSON dict：stableKey → Bool。
    /// 默认 true（新显示器接入即参与联动、映射 0~100）；字典只记录显式关闭（false）的屏。
    static let haBrightnessFollowKey = "haBrightnessFollowLevels"

    static func haBrightnessFollow(for stableKey: String) -> Bool {
        guard let dict = UserDefaults.standard.dictionary(forKey: haBrightnessFollowKey) as? [String: Bool],
              let v = dict[stableKey] else { return true }
        return v
    }

    static func setHABrightnessFollow(_ follow: Bool, for stableKey: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: haBrightnessFollowKey) as? [String: Bool]) ?? [:]
        if follow { dict.removeValue(forKey: stableKey) } else { dict[stableKey] = false }
        UserDefaults.standard.set(dict, forKey: haBrightnessFollowKey)
    }

    /// 有亮度映射配置的 stableKey 集合（min / max / follow 三个字典的键并集）。
    /// 设置面板据此把「配置过但当前不在线」的显示器留在列表里。
    static func haBrightnessConfiguredKeys() -> Set<String> {
        let mins = (UserDefaults.standard.dictionary(forKey: haBrightnessMinKey) as? [String: Int])?.keys ?? [:].keys
        let maxs = (UserDefaults.standard.dictionary(forKey: haBrightnessMaxKey) as? [String: Int])?.keys ?? [:].keys
        let follows = (UserDefaults.standard.dictionary(forKey: haBrightnessFollowKey) as? [String: Bool])?.keys ?? [:].keys
        return Set(mins).union(maxs).union(follows)
    }

    /// 显示器名缓存：断开后列表仍能显示名字（查不到回落 stableKey）。
    static func haDisplayName(for stableKey: String) -> String {
        (UserDefaults.standard.dictionary(forKey: haDisplayNamesKey) as? [String: String])?[stableKey]
            ?? stableKey
    }

    static func setHADisplayName(_ name: String, for stableKey: String) {
        var dict = (UserDefaults.standard.dictionary(forKey: haDisplayNamesKey) as? [String: String]) ?? [:]
        guard dict[stableKey] != name else { return }
        dict[stableKey] = name
        UserDefaults.standard.set(dict, forKey: haDisplayNamesKey)
    }

    /// #02-4 解锁自动 Sidecar 开关（默认开；键未写入过按默认处理）。
    static var sidecarAutoConnectEnabled: Bool {
        guard UserDefaults.standard.object(forKey: sidecarAutoConnectEnabledKey) != nil else { return true }
        return UserDefaults.standard.bool(forKey: sidecarAutoConnectEnabledKey)
    }

    static func setSidecarAutoConnectEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: sidecarAutoConnectEnabledKey)
    }

    /// 桥运行时是否阻止 Mac 空闲睡眠（默认开启）。
    static var haKeepAwake: Bool {
        guard UserDefaults.standard.object(forKey: haKeepAwakeKey) != nil else { return true }
        return UserDefaults.standard.bool(forKey: haKeepAwakeKey)
    }

    /// HA 设备名（家庭 App / HA 设备列表里显示的名字）。空串视为未设置，回落默认。
    static let haDeviceNameDefault = "显示器"

    static var haDeviceName: String {
        let v = UserDefaults.standard.string(forKey: haDeviceNameKey) ?? ""
        return v.isEmpty ? haDeviceNameDefault : v
    }

    static func setHADeviceName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == haDeviceNameDefault {
            UserDefaults.standard.removeObject(forKey: haDeviceNameKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: haDeviceNameKey)
        }
        notifyHAConfigChanged()
    }

    /// #02-3 任一配置变化统一走这里：写 UserDefaults + 发通知，桥据此重连 / 停止。
    static func notifyHAConfigChanged() {
        NotificationCenter.default.post(name: .toolboxHADisplayDidChange, object: nil)
    }

    /// 平滑变化开关的默认值（默认开启）。
    static let smoothAnimationDefault = true

    /// 平滑变化开关（默认开启；键未写入过时按默认值处理；用户显式关闭过则保持关闭）。
    /// 关闭时窗口立即跳到目标帧。
    static var smoothAnimation: Bool {
        guard UserDefaults.standard.object(forKey: smoothAnimationKey) != nil else {
            return smoothAnimationDefault
        }
        return UserDefaults.standard.bool(forKey: smoothAnimationKey)
    }

    /// #01-2 平滑变换每帧步长的默认值（单位 pt）。
    static let animationStepPtDefault = 100

    /// #01-2 平滑变换每帧步长（单位 pt）。**0 = 不做过渡（瞬移）**（用户约定）；
    /// 未设置、或超出 0~100 时回落到默认 100。
    /// ⚠️ 必须先判空：UserDefaults.integer 对不存在的键返回 0，而 0 恰是合法值
    /// （= 瞬移）——不判空会导致「从没设置过的用户永远瞬移」（2026-12-03 实际事故，
    /// 设置面板显示默认 100、实际读 0）。ejectLockHoldMs 的判空写法是同类正确范例。
    static var animationStepPt: Int {
        guard UserDefaults.standard.object(forKey: animationStepPtKey) != nil else {
            return animationStepPtDefault
        }
        let v = UserDefaults.standard.integer(forKey: animationStepPtKey)
        return (0...100).contains(v) ? v : animationStepPtDefault
    }

    // MARK: - #02-1 亮度平滑追赶速率

    /// 亮度平滑追赶的步进间隔（每移动 **1% 显示器亮度** 的毫秒数）。
    /// 每 tick 移动 `max/100` 个 DDC 单位（至少 1），不同满量程（100 / 255 / 101…）
    /// 的显示器走完时间一致，速率按百分比归一。1 = 最快；默认 30（满量程约 3s 走完）。
    /// DDC 最小单位 = 满量程的 1/max（VCP 上报，常见 1/100），无法更细；能调的是速率。
    /// 开放给用户实测（2026-12-07：原「1ms/最小单位」的诉求落到这里）。
    static let chaseStepIntervalMsKey = "chaseStepIntervalMs"
    static let chaseStepIntervalMsDefault = 30

    static var chaseStepIntervalMs: Int {
        guard UserDefaults.standard.object(forKey: chaseStepIntervalMsKey) != nil else {
            return chaseStepIntervalMsDefault
        }
        let v = UserDefaults.standard.integer(forKey: chaseStepIntervalMsKey)
        return (1...1000).contains(v) ? v : chaseStepIntervalMsDefault
    }

    static func setChaseStepIntervalMs(_ v: Int) {
        UserDefaults.standard.set(v, forKey: chaseStepIntervalMsKey)
    }

    // MARK: - #02-1 亮度按键步幅

    /// 亮度键每次按下调整的 DDC 满量程百分比（1~50），**默认 5%**（2026-12-08 用户要求）。
    ///
    /// 亮度原走 16 档模型（每档 = 1/16 ≈ 6.25%），档位粒度与用户直觉不符，也无法细调。
    /// 现与音量统一：直接在 DDC 值域上按百分比加减，档位缓存只按百分比反推供状态显示。
    /// DDC 硬件最小单位是满量程 1/max（通常 1/100 = 1%）；此值决定每次按键跨多少个单位。
    static let brightnessStepPercentKey = "brightnessStepPercent"
    static let brightnessStepPercentDefault = 5

    static var brightnessStepPercent: Int {
        guard UserDefaults.standard.object(forKey: brightnessStepPercentKey) != nil else {
            return brightnessStepPercentDefault
        }
        let v = UserDefaults.standard.integer(forKey: brightnessStepPercentKey)
        return min(50, max(1, v))
    }

    static func setBrightnessStepPercent(_ v: Int) {
        UserDefaults.standard.set(min(50, max(1, v)), forKey: brightnessStepPercentKey)
    }

    /// #01-1 离散居中每帧步长的默认值（单位 pt）。
    static let adaptiveCenterStepPtDefault = 100

    /// #01-1「居中动画」开关的默认值（默认开启）。
    static let adaptiveCenterAnimationDefault = true

    /// #01-1「居中动画」开关（默认开启；键未写入过时按默认值处理；用户显式关闭过则保持关闭）。
    /// 关闭时离散居中直接瞬移到目标，不启动 PositionChaser。
    static var adaptiveCenterAnimation: Bool {
        guard UserDefaults.standard.object(forKey: adaptiveCenterAnimationKey) != nil else {
            return adaptiveCenterAnimationDefault
        }
        return UserDefaults.standard.bool(forKey: adaptiveCenterAnimationKey)
    }

    /// #01-1 离散居中每帧步长（单位 pt）。**0 = 不做过渡（瞬移）**（用户约定）；
    /// 未设置、或超出 0~1000 时回落到默认 100。
    static var adaptiveCenterStepPt: Int {
        // 判空理由同 animationStepPt：键不存在时 integer 返回 0（= 瞬移的合法值）。
        guard UserDefaults.standard.object(forKey: adaptiveCenterStepPtKey) != nil else {
            return adaptiveCenterStepPtDefault
        }
        let v = UserDefaults.standard.integer(forKey: adaptiveCenterStepPtKey)
        return (0...1000).contains(v) ? v : adaptiveCenterStepPtDefault
    }

    /// 触控板反馈强度的默认档位（「轻」= `.alignment` 单脉冲，最不打扰的一档）。
    static let hapticStrengthDefault = HapticStrength.light.rawValue

    /// 读取触控板反馈强度档位。
    /// 键未写入过时按默认「轻」处理 —— `integer(forKey:)` 在键不存在时返回 0，
    /// 恰好与「轻」一致；仍显式判空，避免默认值将来改成非 0 档时静默错位。
    static var hapticStrength: HapticStrength {
        guard UserDefaults.standard.object(forKey: hapticStrengthKey) != nil else { return .light }
        return HapticStrength(rawValue: UserDefaults.standard.integer(forKey: hapticStrengthKey)) ?? .light
    }

    /// 两个面积阈值的共用默认值（宽×高，逻辑分辨率² / 点²）。
    /// 原取 iPhone 镜像主窗口 326×719 = 234_394 向上留余量后的 240_000；
    /// 2026-12-07 提升到 255_000：覆盖迅雷「新建下载任务」窗口 596×422 = 251_512。
    /// 拆分后两项各自独立，但默认都沿用此值，因此升级后行为与旧版「最小窗口面积」完全一致。
    /// 覆盖调度中心缩略窗口、系统小浮层、最小化窗口等。
    static let windowAreaDefault = 255_000

    /// 读取某条功能路径忽略小窗口的面积阈值；键未写入时按默认值，非法值收敛到 0~100000000。
    /// `0` = 不启用该规则（该功能对所有尺寸的窗口都参与）。
    static func windowAreaThreshold(for feature: IgnoreFeature) -> Int {
        let key: String
        switch feature {
        case .adaptiveCenter: key = ignoreAdaptiveCenterAreaKey
        case .reset: key = ignoreResetAreaKey
        }
        guard UserDefaults.standard.object(forKey: key) != nil else { return windowAreaDefault }
        let v = UserDefaults.standard.integer(forKey: key)
        return min(100_000_000, max(0, v))
    }

    /// 首次启动时把旧版单一「最小窗口面积」迁移到拆分后的两个独立阈值。
    /// 两个新键各自判断：已存在（含用户显式设过 0）完全不动；旧键不存在时用默认值播种。
    /// 旧键保留不删，方便回滚到旧版。
    static func registerWindowAreaDefaults() {
        let d = UserDefaults.standard
        let seed = d.object(forKey: legacyMinimumWindowAreaKey) != nil
            ? min(100_000_000, max(0, d.integer(forKey: legacyMinimumWindowAreaKey)))
            : windowAreaDefault
        for key in [ignoreAdaptiveCenterAreaKey, ignoreResetAreaKey] where d.object(forKey: key) == nil {
            d.set(seed, forKey: key)
        }
    }

    // MARK: 横向不可拉伸的 App（#01-2 探测结果缓存，#01-1 读取）

    /// 实测「横向拉不动」的 App（设置、计算器这类固定宽度的工具 / 面板窗）。
    /// 由 #01-2 / #01-3 的按轴探测在 `applyFrame` 里顺手写入（探测本来就要写尺寸试一次，
    /// 零额外开销），#01-1 读它决定「完全不碰这扇窗口的位置」。
    /// 存在的理由：固定宽度窗口居中没有任何意义，而 #01-1 只写位置、不可能探测
    /// （探测必须写 AXSize，那是 #01-2 的职责），只能靠 #01-2 的探测结论共享过来。
    static let horizontallyFixedAppsKey = "horizontallyFixedApps"

    /// 该 App 的主窗口是否横向不可拉伸（未探测过 = false，按正常窗口处理）。
    static func isHorizontallyFixed(_ bundleID: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: horizontallyFixedAppsKey) ?? [])
            .contains(bundleID)
    }

    /// 记录 / 清除「横向不可拉伸」结论；只在结论真正变化时写盘。
    static func setHorizontallyFixed(_ fixed: Bool, for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        var list = UserDefaults.standard.stringArray(forKey: horizontallyFixedAppsKey) ?? []
        let has = list.contains(bundleID)
        guard fixed != has else { return }
        if fixed { list.append(bundleID) } else { list.removeAll { $0 == bundleID } }
        UserDefaults.standard.set(list, forKey: horizontallyFixedAppsKey)
        Diag.log("horizontallyFixed app=\(bundleID) → \(fixed)")
    }

    /// 内容约束窗口（宽高比锁定，如视频播放器主窗口）：写非等比尺寸时 App 会把另一轴
    /// 联动缩放、强制保持比例（实测 QuickTime：写 483×955 实得 483×858，比例恒 0.563）。
    /// 这类窗口不能按「全宽」硬拉，只能等比放大；结论由 #01-2 的探测写入（唯一来源），
    /// #01-2 / #01-3 读它按等比目标计算，避免把窗口拽偏。
    static let aspectLockedAppsKey = "aspectLockedApps"

    static func isAspectLocked(_ bundleID: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: aspectLockedAppsKey) ?? []).contains(bundleID)
    }

    static func setAspectLocked(_ locked: Bool, for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        var list = UserDefaults.standard.stringArray(forKey: aspectLockedAppsKey) ?? []
        let has = list.contains(bundleID)
        guard locked != has else { return }
        if locked { list.append(bundleID) } else { list.removeAll { $0 == bundleID } }
        UserDefaults.standard.set(list, forKey: aspectLockedAppsKey)
        Diag.log("aspectLocked app=\(bundleID) → \(locked)")
    }

    /// 读取中心磁吸范围比例（0~1 的小数）；未设置按默认 8%，非法值收敛到 1~20%。
    /// 水平按可见区宽、垂直按可见区高分别计算，窗口中心需同时落在两个范围内才算进入磁吸区。
    static var snapRatio: CGFloat {
        guard UserDefaults.standard.object(forKey: snapRatioKey) != nil else {
            return CGFloat(snapRatioPercentDefault) / 100
        }
        let v = UserDefaults.standard.integer(forKey: snapRatioKey)
        return CGFloat(min(20, max(1, v))) / 100
    }

    /// 窄模式的目标宽度（按「窄窗口模式」单选器）。
    /// - Note: 竖屏自适应的统一全宽布局由 `WindowManager.targetFrame` 提前接管，此处不重复判断竖屏。
    static func narrowWidth(for screen: NSScreen) -> CGFloat {
        narrowWidthSource.width(for: screen)
    }

    // MARK: - 忽略的 App

    /// 内置默认项：iPhone 镜像（`com.apple.ScreenContinuity`，运行时实测的 Bundle ID）。
    /// 只在复位例外列表里（点菜单栏图标不把它拉成大窗口），自适应居中照常生效。
    static let ignoredAppsDefault: [IgnoredApp] = [
        IgnoredApp(bundleID: "com.apple.ScreenContinuity",
                   name: "iPhone镜像",
                   skipAdaptiveCenter: false,
                   skipReset: true),
    ]

    /// 读取忽略列表。键未写入（老版本升级）或损坏时回落到内置默认项；
    /// 显式存过空数组则保持为空，用户删掉 iPhone 镜像后不会被重新加回来。
    /// 顺带按 Bundle ID 去重，避免手工写偏好造成同一 App 出现多行。
    static var ignoredApps: [IgnoredApp] {
        guard let data = UserDefaults.standard.data(forKey: ignoredAppsKey),
              let apps = try? JSONDecoder().decode([IgnoredApp].self, from: data) else {
            return ignoredAppsDefault
        }
        var seen = Set<String>()
        return apps.filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID).inserted }
    }

    static func setIgnoredApps(_ apps: [IgnoredApp]) {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        UserDefaults.standard.set(data, forKey: ignoredAppsKey)
    }

    /// 首次启动时把默认列表写入 UserDefaults，让偏好状态显式可见（`defaults read` 可查）。
    static func registerIgnoredAppsDefault() {
        if UserDefaults.standard.object(forKey: ignoredAppsKey) == nil {
            setIgnoredApps(ignoredAppsDefault)
        }
    }

    /// 按 Bundle ID 查忽略规则；不在列表里返回 nil。
    /// - Note: **列表优先级高于两个面积阈值** —— 列表里的 App 就是对应功能的例外，
    ///   「忽略自适应居中的窗口面积」/「忽略复位的窗口面积」都不再叠加，
    ///   否则「不在列表 = 功能生效」会被按尺寸的一刀切悄悄覆盖。
    ///   未列入列表的 App 由调用方继续走面积规则。
    static func ignoredApp(for bundleID: String) -> IgnoredApp? {
        guard !bundleID.isEmpty else { return nil }
        return ignoredApps.first { $0.bundleID == bundleID }
    }
}

/// 窄窗口模式下窗口宽度的取值方式。
enum NarrowWidthSource: Int {
    /// 屏幕横向分辨率的一半（默认）。
    case halfScreenWidth = 0
    /// 取屏幕高度作为窄模式宽度。
    case screenHeight = 1

    func width(for screen: NSScreen) -> CGFloat {
        switch self {
        case .halfScreenWidth: return screen.frame.width / 2
        case .screenHeight: return screen.frame.height
        }
    }
}

/// 窗口目标比例模式：宽模式（默认）或窄模式。
/// - Note: rawValue 与既有偏好值保持一致，改动会导致已保存的设置失效。
enum WindowMode: Int {
    case wide = 0
    case narrow = 1
}

/// App 模式记录的三态（#01-2 设置页「App 模式记录」列表，2026-12-07）。
/// 存储沿用 `windowMode.<bundleID>` 键：0/1 与旧 WindowMode 值完全兼容，2 = 忽略。
/// 忽略态 = 复位（#01-2）与激活对齐（#01-3）都不介入；例外列表的 skipReset 已迁移至此。
/// - Note: rawValue 已有持久化值，不可改动。
enum AppModeRecord: Int {
    case wide = 0
    case narrow = 1
    case ignored = 2
}

/// 触控板反馈的「强度」档位。
/// - Note: Apple 的 `NSHapticFeedbackManager` **没有强度参数**，`perform(_:performanceTime:)`
///   只有 3 种 `FeedbackPattern`（`generic` / `alignment` / `levelChange`），实际力度由系统
///   按设备与用户偏好决定。这里用「反馈模式 + 脉冲数」组合出三档可感知的强弱。
enum HapticStrength: Int {
    case light = 0
    case medium = 1
    case strong = 2

    var pattern: NSHapticFeedbackManager.FeedbackPattern {
        switch self {
        case .light: return .alignment      // Apple 刻意做得最轻的「对齐」反馈
        case .medium: return .generic
        case .strong: return .levelChange   // 离散档位变化，更 firm 的 detent
        }
    }

    /// 一次反馈事件内的脉冲数（间隔 80ms）。轻档单脉冲，中 / 强档双脉冲。
    /// 不连发 3 次以上：Apple 警告过度反馈会被当成故障、促使用户彻底关闭触觉反馈。
    var pulseCount: Int {
        switch self {
        case .light: return 1
        case .medium, .strong: return 2
        }
    }
}

extension Preferences {
    private static func modeKey(for bundleID: String) -> String { "windowMode.\(bundleID)" }

    /// 读取某 App 记忆的窗口模式；未记录时默认宽模式。
    static func windowMode(for bundleID: String) -> WindowMode {
        let raw = UserDefaults.standard.integer(forKey: modeKey(for: bundleID))
        return WindowMode(rawValue: raw) ?? .wide
    }

    /// 记忆某 App 的窗口模式（持久化到 UserDefaults）。
    static func setWindowMode(_ mode: WindowMode, for bundleID: String) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey(for: bundleID))
        NotificationCenter.default.post(name: .toolboxWindowModeDidChange, object: nil)
    }

    /// 读取某 App 的三态模式记录；未记录时返回 nil（调用方回落宽模式 / 面积规则）。
    /// 判定语义：有记录 → 记录说了算（忽略态跳过，宽 / 窄态豁免面积规则）；无记录 → 面积规则。
    static func appModeRecordIfPresent(for bundleID: String) -> AppModeRecord? {
        guard UserDefaults.standard.object(forKey: modeKey(for: bundleID)) != nil else { return nil }
        return AppModeRecord(rawValue: UserDefaults.standard.integer(forKey: modeKey(for: bundleID)))
    }

    /// 读取某 App 的三态模式记录（无记录按宽，无缺省值）。
    static func appModeRecord(for bundleID: String) -> AppModeRecord {
        appModeRecordIfPresent(for: bundleID) ?? .wide
    }

    /// 写入某 App 的三态模式记录（设置页列表用）。
    static func setAppModeRecord(_ record: AppModeRecord, for bundleID: String) {
        UserDefaults.standard.set(record.rawValue, forKey: modeKey(for: bundleID))
        NotificationCenter.default.post(name: .toolboxWindowModeDidChange, object: nil)
    }

    /// 所有已记录模式 / 忽略状态的 App（设置页列表用），按 bundleID 排序。
    /// 只有显式写过的键才出现；未记录的 App 一律按默认宽模式处理（无缺省值）。
    static func allWindowModes() -> [(bundleID: String, record: AppModeRecord)] {
        let prefix = "windowMode."
        var out: [(bundleID: String, record: AppModeRecord)] = []
        for (key, value) in UserDefaults.standard.dictionaryRepresentation()
        where key.hasPrefix(prefix) {
            guard let raw = value as? Int, let record = AppModeRecord(rawValue: raw) else { continue }
            out.append((String(key.dropFirst(prefix.count)), record))
        }
        return out.sorted { $0.bundleID < $1.bundleID }
    }

    /// 删除某 App 的模式记录（设置页手动删除用）；删除后回落到默认宽模式。
    static func removeWindowMode(for bundleID: String) {
        UserDefaults.standard.removeObject(forKey: modeKey(for: bundleID))
        NotificationCenter.default.post(name: .toolboxWindowModeDidChange, object: nil)
    }

    /// 一次性迁移（2026-12-07）：旧「例外 App」列表里勾了「复位」的条目并入三态模式记录
    /// （忽略态），并清掉条目的 skipReset——例外列表从此只服务 #01-1 自适应居中，
    /// 复位的忽略统一由「App 模式记录」管理。仅执行一次（键 appModeRecordMigrationDone）。
    static func migrateSkipResetToAppModeRecords() {
        guard UserDefaults.standard.object(forKey: "appModeRecordMigrationDone") == nil else { return }
        var apps = IgnoredAppsStore.shared.apps
        for app in apps where app.skipReset {
            setAppModeRecord(.ignored, for: app.bundleID)
        }
        apps = apps.map { a -> IgnoredApp in
            var copy = a; copy.skipReset = false; return copy
        }
        apps.removeAll { !$0.skipAdaptiveCenter && !$0.skipReset }
        IgnoredAppsStore.shared.replaceAll(apps)
        UserDefaults.standard.set(true, forKey: "appModeRecordMigrationDone")
    }

    // MARK: - 各 App 在指定模式下「系统实际呈现」的有效布局

    /// 记录某 App 在某模式下「写入目标帧后系统实际呈现的帧」（含收尾居中后的位置）。
    ///
    /// 背景：部分 App（企业微信等）有最小宽度限制，会夹断 `AXSize` 写入，窗口实际尺寸
    /// 永远达不到模式目标宽度，仅凭「当前帧 vs 目标帧」比对会永远判定为「未摆正」，
    /// 导致无法切换回另一个模式。有效布局就是「本 App 在该模式下可实际达到的最终形态」，
    /// 由 `WindowManager.adjustCurrentWindow` 参与已摆正判定的兜底。
    private static func effectiveFrameKey(for bundleID: String, mode: WindowMode) -> String {
        "effectiveFrame.\(mode.rawValue).\(bundleID)"
    }

    static func setEffectiveFrame(_ frame: CGRect, mode: WindowMode, for bundleID: String) {
        let value = "\(frame.origin.x),\(frame.origin.y),\(frame.width),\(frame.height)"
        UserDefaults.standard.set(value, forKey: effectiveFrameKey(for: bundleID, mode: mode))
    }

    static func effectiveFrame(mode: WindowMode, for bundleID: String) -> CGRect? {
        let key = effectiveFrameKey(for: bundleID, mode: mode)
        guard let value = UserDefaults.standard.string(forKey: key) else { return nil }
        let parts = value.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4 else { return nil }
        return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    // MARK: - #01-3 激活对齐

    /// 激活窗口时对齐记忆布局：治照片等 App 重开 / 内部时机把窗口缩回自己存档的旧帧。
    /// 服务本体在 `ReopenRealignment`（#01 模块），这里只存开关。
    static let reopenRealignKey = "reopenRealign"
    static let reopenRealignDefault = true

    static var reopenRealign: Bool {
        guard UserDefaults.standard.object(forKey: reopenRealignKey) != nil else {
            return reopenRealignDefault
        }
        return UserDefaults.standard.bool(forKey: reopenRealignKey)
    }

    static func setReopenRealign(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: reopenRealignKey)
    }
}

/// 「例外 App」列表里的一项。两个布尔量都是 **true = 该功能对此 App 不生效**。
/// 以 Bundle ID 为唯一标识（`id`），比显示名稳定：系统本地化名、用户改 App 名都不会失效。
struct IgnoredApp: Codable, Identifiable, Equatable {
    var bundleID: String
    /// 设置界面显示的名称（来自 `NSRunningApplication.localizedName` 或 App 包信息）。
    var name: String
    /// true：自适应居中不生效。
    var skipAdaptiveCenter: Bool
    /// true：手动复位（点菜单栏图标）不生效。
    var skipReset: Bool

    var id: String { bundleID }
}

/// 受忽略列表控制的两条功能路径。
enum IgnoreFeature {
    case adaptiveCenter
    case reset
}
