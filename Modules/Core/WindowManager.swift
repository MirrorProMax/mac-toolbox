import Cocoa
import Foundation
import CoreGraphics
import ApplicationServices
import QuartzCore

/// 使用 Accessibility API 调整“当前置顶（焦点）窗口”的位置与大小。
struct WindowManager {
    /// 窗口中心相对目标布局中心的允许偏差（pt）。用于判定「是否真的摆正」。
    /// 2pt 与 `isAtTarget(.narrow)` 的垂直容差一致：手动拖偏后一律先归位，再点才切换模式。
    private static let centerTolerance: CGFloat = 2

    /// 将当前焦点窗口按规则复位到它所在的屏幕。
    ///
    /// 每个 App 会记忆自己的目标比例（宽模式 / 窄模式，见 `WindowMode`）。
    /// - 默认（未记忆）为宽模式：优先用宽模式布局复位。
    /// - 若窗口「已处于当前目标布局」**且**窗口中心落在目标布局的中心范围内，
    ///   说明用户意图是切换比例，则翻转并记忆该 App 的模式，再应用新布局。
    /// - 否则直接按当前模式复位：把窗口归位居中（窄模式还会把被拉伸的高度补齐到上下贴边），
    ///   不翻转模式。窗口被拖到屏幕一侧时属于这种情况。
    /// 上次弹「辅助功能」授权框的时间：用户连点复位按钮时只弹一次，不再刷屏。
    private static var lastPermissionPromptAt = Date.distantPast

    /// 窗口稳定身份：CGWindowID（`_AXUIElementGetWindow`，Rectangle / yabai 同款私有接口）。
    ///
    /// 背景：systemwide AX 焦点查询在部分机器上常态失败（-25212），`focusedWindow()` 会
    /// 在「systemwide 主链路」与「前台 App 兜底链路」之间来回切换；Electron 应用（如微信
    /// 开发者工具，bundle 仍是默认 `com.github.Electron`）的 AX 窗口节点还会重建。同一扇
    /// 窗口在不同时刻可能拿到 `CFEqual` 不相等的 AXUIElement 实例，调用方若按实例比较
    /// 会把它误判成「窗口切换 / 首次激活」。CGWindowID 跨实例、跨链路稳定；读取失败
    /// 返回 nil，调用方回退 `CFEqual`。
    @_silgen_name("_AXUIElementGetWindow")
    private static func axGetWindowID(_ window: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

    static func windowID(_ window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return axGetWindowID(window, &id) == .success ? id : nil
    }

    static func adjustCurrentWindow() {
        // 需要辅助功能权限；未授权则弹出系统授权提示后返回。
        if !AXIsProcessTrusted() {
            let now = Date()
            if now.timeIntervalSince(lastPermissionPromptAt) > 5 {
                lastPermissionPromptAt = now
                let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as CFString
                let dict: [AnyHashable: Any] = [promptKey: kCFBooleanTrue!]
                let options = NSDictionary(dictionary: dict) as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            return
        }

        // 若上一次变换还没结束，先把「实际」跳到「目标」收尾，避免用中间帧判定布局。
        finishActiveChaser()

        guard let window = focusedWindow() else {
            Diag.log("click skip: focusedWindow 为 nil（无焦点应用 / 无焦点窗口 / 前台是系统桥接进程）")
            return
        }
        guard let axFrame = getFrame(window) else {
            Diag.log("click skip: 焦点窗口拿不到 frame")
            return
        }
        // AX 回读可能停留在「请求值」：App 夹断尺寸（最小宽度等）后自行调整位置保持中心时，
        // AX position 属性不一定同步（WorkBuddy 实测：AX 报 x=2203，真实渲染在 x=2087，
        // 差 116pt）。判定与布局一律优先用 CG 渲染帧（窗口真实呈现），拿不到才退回 AX 帧；
        // 写入仍走 AX。
        let frame = judgingFrame(window) ?? axFrame

        // 目标 App 的 Bundle ID：既用于记忆其窗口比例偏好，也用于「忽略的 App」判定。
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""

        // 三态模式记录：只有用户显式选了「忽略」的 App 才跳过复位。
        // 手动点复位是明确意图，面积小也要尝试复位——2026-12-11 用户要求：
        // 小窗口若没触发自动复位（#01-3 也受面积阈值挡着），手动点时仍应复位。
        // 因此手动路径不再看「忽略复位的窗口面积」阈值；该阈值只约束自动复位（#01-3）。
        // 宽 / 窄态记录不影响是否复位（只决定目标布局），无需在这里判断。
        if let record = Preferences.appModeRecordIfPresent(for: bundleID), record == .ignored {
            return
        }

        // 找到窗口中心所在的屏幕。
        guard let screen = (NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) })
            ?? NSScreen.main
            ?? NSScreen.screens.first else { return }
        // 与屏幕等大的窗口（Finder 桌面视图等）不复位：AX 不可见的小浮窗（如 Steam
        // 拖动安装器，2026-12-07 实录）前台时，AX 焦点窗口会落到桌面窗口（与屏幕等大），
        // 面积规则对它无效，复位它只会把桌面视图拖走。
        if abs(frame.width - screen.frame.width) <= 2, abs(frame.height - screen.frame.height) <= 2 {
            Diag.log("click skip: 窗口与屏幕等大(\(frame))，视为桌面/覆盖层，不复位")
            return
        }
        let visible = screen.visibleFrame
        // 「左右预留」由「台前调度检测」开关 + 系统台前调度状态共同决定：
        // 开关关闭、或系统台前调度关闭 → 0（宽模式占满可见宽度，不预留）。
        // 竖屏自适应会提前接管布局，完全绕过这个值；
        // 宽模式布局里「最小宽度」的优先级更高，必要时会把这里的预留压缩到 0。
        let margin = Preferences.effectiveMargin

        // 当前 App 记忆的窗口比例模式（默认宽模式）。
        let mode = Preferences.windowMode(for: bundleID)

        // 用户约定（2026-12-03）：目标是窄模式时，点击复位**直接切宽模式**，不要求
        // 「实际已摆正到窄目标」。窄目标常因 App 最小宽度夹断而不可达（WorkBuddy：
        // 目标 567.5pt → 实际最小 800pt），「实际追上目标才允许翻转」的门禁会永久卡死
        // 在 reposition 分支，永远切不回宽模式。切宽本身也完成归位（居中占满可见区）。
        // 竖屏自适应下两种模式目标布局相同，翻转无意义，不适用本捷径，落入原逻辑。
        if mode == .narrow && !portraitAdaptiveEnabled(for: screen) {
            Preferences.setWindowMode(.wide, for: bundleID)
            let wideTarget = targetFrame(for: .wide,
                                         frame: frame,
                                         visible: visible,
                                         screen: screen,
                                         margin: margin,
                                         bundleID: bundleID)
            Diag.log("click app=\(bundleID) narrow->wide direct toggle, frame=\(frame) target=\(wideTarget)")
            applyFrame(window, from: frame, to: wideTarget, mode: .wide, bundleID: bundleID)
            return
        }

        // 当前模式对应的目标布局。
        let target = targetFrame(for: mode,
                                 frame: frame,
                                 visible: visible,
                                 screen: screen,
                                 margin: margin,
                                 bundleID: bundleID)

        // 判断窗口是否已处于当前模式的布局：
        // 宽模式按“宽度 + 水平居中”判定；窄模式按“宽度命中 + 上下铺满可见区”判定（含等比缩小兜底）。
        var atTarget = isAtTarget(mode: mode, frame: frame, visible: visible,
                                  screen: screen, margin: margin, bundleID: bundleID)
        // 兜底：部分 App（企业微信等）有最小宽度限制，会夹断 AXSize 写入，窗口实际尺寸
        // 永远达不到窄模式目标宽度，`isAtTarget` 的三项判据全部不成立 → 永远判「未摆正」，
        // 每次点击都重复摆正、无法切换回宽模式。这里用「上次写入目标后系统实际呈现的帧」
        // （该 App 在当前模式下的有效布局）做比对：当前帧与它一致（容差 2pt）说明布局
        // 已是本 App 可达到的最终形态，视为已摆正，允许进入切换分支。
        // 用户拖动过窗口时位置对不上，仍走「复位」分支，既有行为不受影响。
        if !atTarget,
           let effective = Preferences.effectiveFrame(mode: mode, for: bundleID),
           abs(frame.origin.x - effective.origin.x) <= 2,
           abs(frame.origin.y - effective.origin.y) <= 2,
           abs(frame.width - effective.width) <= 2,
           abs(frame.height - effective.height) <= 2 {
            atTarget = true
        }
        // 是否「真的摆正」主要看窗口中心在不在目标布局的中心范围内（设计约定）。
        // isAtTarget 的三项判据都不检查水平位置，靠右 640pt 的窗口仍会被判「已在窄模式」而直接翻宽；
        // 且 byAspect 是 `||` 兜底、同样不看位置，只在单项里补 x 判定会被它绕过 —— 门禁必须放最外层。
        // 用中心而非左上角 x：窗口宽度被 App 最大尺寸夹断时 x 对不上，但中心仍可能正确，不应误判。
        let centerAligned = isCenterAligned(frame, target: target)
        Diag.log("click app=\(bundleID) mode=\(mode.rawValue) frame=\(frame) target=\(target) "
            + "atTarget=\(atTarget) centerAligned=\(centerAligned) "
            + "effective=\(Preferences.effectiveFrame(mode: mode, for: bundleID).map { "\($0)" } ?? "nil") "
            + "decision=\(atTarget && centerAligned ? "switch" : "reposition")")
        if atTarget && centerAligned {
            let newMode: WindowMode = (mode == .wide) ? .narrow : .wide
            Preferences.setWindowMode(newMode, for: bundleID)
            let newTarget = targetFrame(for: newMode,
                                        frame: frame,
                                        visible: visible,
                                        screen: screen,
                                        margin: margin,
                                        bundleID: bundleID)
            applyFrame(window, from: frame, to: newTarget, mode: newMode, bundleID: bundleID)
        } else {
            applyFrame(window, from: frame, to: target, mode: mode, bundleID: bundleID)
        }
    }

    // MARK: - 按面积忽略窗口

    /// 该窗口是否因面积被指定功能路径忽略：面积（宽×高）不超过该功能对应的阈值。
    /// - 自适应居中（#01-1） → 「忽略自适应居中的窗口面积」
    /// - 自动复位（#01-3 激活对齐） → 「忽略复位的窗口面积」
    /// - 手动复位（#01-2 点按钮） → 不看面积阈值，显式点击一律尝试复位（2026-12-11）
    /// 判定用 AX 读到的逻辑尺寸（点 pt），与设置项单位一致；阈值 `0` = 不启用该规则。
    /// iPhone 镜像主窗口 326×719 = 234_394 是默认阈值的基准；调度中心缩略窗口、
    /// 系统小浮层、最小化窗口等同属这一类。
    /// - Note: 只对**未列入对应例外列表**的 App 生效：列表里的条目本身就是例外，
    ///   面积规则不再叠加（否则「不在列表 = 功能生效」会被悄悄覆盖）。
    /// 用「不超过」而非「小于」，保证「这个尺寸及以下」被完整覆盖。
    static func isIgnoredByArea(_ frame: CGRect, for feature: IgnoreFeature) -> Bool {
        let threshold = Preferences.windowAreaThreshold(for: feature)
        guard threshold > 0 else { return false }
        return frame.width * frame.height <= CGFloat(threshold)
    }

    // MARK: - 目标布局计算

    /// 竖屏自适应是否生效：开关打开 且 该屏幕高 > 宽。
    private static func portraitAdaptiveEnabled(for screen: NSScreen) -> Bool {
        Preferences.portraitAdaptive && screen.frame.height > screen.frame.width
    }

    /// 计算给定窗口比例模式下应放置的目标矩形。
    /// 关键原则：无论窗口是否可拉伸，最终结果都「居中」到当前屏幕可用区域。
    ///
    /// 内容约束窗口（宽高比锁定）额外过一道 `aspectFit`：它们拉不到全宽，目标必须先等比
    /// 缩放，否则「是否已到位」的判定、激活对齐都会一直追一个根本不可达的宽度。
    /// - Parameter bundleID: 传入时按该 App 是否已被判定为宽高比锁定，决定是否等比缩放。
    static func targetFrame(for mode: WindowMode,
                                    frame: CGRect,
                                    visible: CGRect,
                                    screen: NSScreen,
                                    margin: CGFloat,
                                    bundleID: String? = nil) -> CGRect {
        let base = baseTargetFrame(for: mode, frame: frame, visible: visible,
                                   screen: screen, margin: margin)
        guard let bundleID, Preferences.isAspectLocked(bundleID) else { return base }
        return aspectFit(from: frame, to: base)
    }

    /// 内容约束窗口（宽高比锁定，如视频播放器主窗口）的「等比放大」目标。
    ///
    /// 这类窗口写非等比尺寸时 App 会把另一轴联动缩放、始终保住自己的宽高比，
    /// 所以目标尺寸只能从窗口**当前**宽高比等比放大得出。放大到哪停，取决于先碰到哪个天花板：
    /// - 情形 A（偏方 / 偏窄，如 9:16 竖屏视频）：高度先顶满可见区上下沿 → 停，宽度自然短于目标宽。
    /// - 情形 B（特别宽，如 21:9）：高度远没顶满 → 宽度到目标宽就停。
    /// 两种情况是同一条 `min` 的两个分支：`宽 = min(目标宽, 可见高 × 宽高比)`，高再除回来。
    /// 位置在目标矩形内居中 —— `to` 本身就是居中的布局，所以等价于在可见区内居中。
    /// - Note: 用 `to.height` 当「可见高」：`baseTargetFrame` 的三种布局里 `to.height` 恒等于可见高。
    /// - Note: 幂等 —— 传入已经是等比帧时算出的结果就是它自己。
    static func aspectFit(from frame: CGRect, to target: CGRect) -> CGRect {
        guard frame.width > 1, frame.height > 1, target.height > 0 else { return target }
        let aspect = frame.width / frame.height
        let width = min(target.width, target.height * aspect)
        let height = width / aspect
        return centeredFrame(keeping: CGRect(x: 0, y: 0, width: width, height: height), in: target)
    }

    /// 不考虑「宽高比锁定」的原始目标布局（宽 / 窄两种模式各自的几何）。
    private static func baseTargetFrame(for mode: WindowMode,
                                    frame: CGRect,
                                    visible: CGRect,
                                    screen: NSScreen,
                                    margin: CGFloat) -> CGRect {
        // 竖屏自适应：不分宽模式 / 窄模式，两种模式共用同一个全宽布局。
        // 宽度直接取显示器宽度、x 取屏幕左边缘，完全绕过 margin（即使开着台前调度也不预留）；
        // 高度占满可见区，不侵入菜单栏 / Dock。
        if portraitAdaptiveEnabled(for: screen) {
            return CGRect(x: screen.frame.minX,
                          y: visible.minY,
                          width: screen.frame.width,
                          height: visible.height)
        }
        switch mode {
        case .wide:
            // 宽模式：先按「左右预留」算宽度，再用「最小宽度」保底，
            // 上下占满可用区域（铺满上下，受 Dock/菜单栏影响的可见区）。
            //
            // margin 由 `Preferences.effectiveMargin` 给出：只有「台前调度检测」开关开启
            // 且系统台前调度确实开启时才非 0，其余情况一律 0。
            //
            // 「最小宽度」优先于「左右预留」：小屏幕上按 margin 预留后的宽度若不足
            // 最小宽度，预留会被自动压缩（左右仍对称、窗口始终水平居中）；压缩到 0 时
            // 窗口顶到可见区左右两边。可见宽本身小于最小宽度时取可见宽，绝不超出屏幕。
            // 数学上：width = max(可见宽 - 2×margin, min(最小宽度, 可见宽))，
            //        x = visible.minX + (visible.width - width) / 2。
            let reservedWidth = max(0, visible.width - margin * 2)
            let floorWidth = min(Preferences.minimumWidth, visible.width)
            let width = max(reservedWidth, floorWidth)
            let x = visible.minX + (visible.width - width) / 2
            return CGRect(x: x,
                          y: visible.minY,
                          width: width,
                          height: visible.height)
        case .narrow:
            // 窄模式：宽度由「窄窗口模式」单选器决定（竖屏自适应时由上面的统一布局接管）。
            // 判定处调用同一个 `Preferences.narrowWidth(for:)`，保持一致。
            // 高度占满可见区（y = visible.minY, height = visible.height），上下顶到菜单栏下沿 / Dock 上沿。
            // 直接按可见高写入，使布局与判定共用同一份精确目标，避免系统夹断高度后居中产生偏移。
            let width = Preferences.narrowWidth(for: screen)
            return centeredFrame(keeping: CGRect(x: 0, y: 0, width: width, height: visible.height), in: visible)
        }
    }

    /// 判断窗口是否已处于指定模式的布局。
    /// - 宽模式：仅按“宽度 + 水平居中”判定，不依赖高度（高度受 Dock 影响不可靠）。
    ///   目标宽度同时受台前调度预留与「最小宽度」保底影响，与布局共用 `targetFrame`，不会不一致。
    /// - 窄模式：宽度命中目标宽度 **且** 垂直方向占满可见区，才算真正到位；
    ///   只满足宽度（例如用户手动拉伸过高度）视为「未摆正」，按当前模式复位补齐上下，不翻转模式。
    ///   另保留「宽高比接近目标比」兜底，覆盖被最大尺寸 / 台前调度等比缩小、系统写不到目标高度的窗口。
    /// - 注意：本函数**不判定窗口中心 / 水平位置**。位置是否到位由 `adjustCurrentWindow`
    ///   的 `isCenterAligned` 门禁统一负责，这样 `byAspect` 兜底也受同一约束。
    /// - Note: App 最小宽度夹断导致目标帧**不可达**的场景，由 `adjustCurrentWindow`
    ///   的「有效布局帧」比对兜底（见 `Preferences.effectiveFrame`），这里不处理。
    static func isAtTarget(mode: WindowMode,
                                   frame: CGRect,
                                   visible: CGRect,
                                   screen: NSScreen,
                                   margin: CGFloat,
                                   bundleID: String? = nil) -> Bool {
        // 竖屏自适应下两种模式的目标布局完全相同，切换模式已无意义：
        // 始终按「未到位」处理，每次触发只把窗口摆正到统一的全宽布局，也不翻转记忆的模式。
        if portraitAdaptiveEnabled(for: screen) { return false }
        switch mode {
        case .wide:
            let wideTarget = targetFrame(for: .wide, frame: frame, visible: visible,
                                         screen: screen, margin: margin, bundleID: bundleID)
            let widthOK = abs(frame.width.rounded() - wideTarget.width.rounded()) <= 1
            let xOK = abs(frame.origin.x.rounded() - wideTarget.origin.x.rounded()) <= 1
            return widthOK && xOK
        case .narrow:
            // 宽高比锁定的窗口按等比目标比宽度：目标宽可能被高度顶满压低（情形 A），
            // 此时「命中 narrowWidth」永远不成立，必须用同一份等比目标判定。
            let narrowTarget = targetFrame(for: .narrow, frame: frame, visible: visible,
                                           screen: screen, margin: margin, bundleID: bundleID)
            let narrowWidth = narrowTarget.width
            // 与布局共用同一个目标帧：宽度命中 + 上下贴合可见区，才算「已摆正」。
            // 手动拉伸过高度时宽度仍对，但 verticalOK 为 false → 视为未到位，
            // 按当前模式复位补齐上下，不翻转到宽模式。
            let byWidth = abs(frame.width - narrowWidth) <= 1
            let verticalOK = abs(frame.height - narrowTarget.height) <= 2
                && abs(frame.origin.y - narrowTarget.origin.y) <= 2
            // 兜底：部分 App（如 Safari）有最大尺寸限制、或台前调度会等比缩小窗口，
            // 此时宽度 / 高度都达不到目标，但宽高比仍接近窄模式目标比，也视为已在窄模式，
            // 否则这类被夹断的窗口永远检测不到“已在窄模式”，无法切回宽模式。
            // 宽度选「屏幕的高度」时，因目标高改用可见高，目标比约为 1.02 而非严格 1:1。
            let byAspect = frame.height > 0 && narrowTarget.height > 0
                && abs(frame.width / frame.height - narrowWidth / narrowTarget.height) <= 0.02
            return (byWidth && verticalOK) || byAspect
        }
    }

    /// 窗口中心是否落在目标布局的中心范围内。
    /// 只有「布局已到位」且「中心也在范围内」才允许翻转模式；否则按当前模式复位归位。
    /// 以中心而非 `origin.x` 为准，兼容被 App 最大尺寸夹断、宽度达不到目标但整体仍居中的窗口。
    /// - Note: 声明为 internal 便于单独验证，不改变运行时行为。
    static func isCenterAligned(_ frame: CGRect, target: CGRect) -> Bool {
        abs(frame.midX - target.midX) <= centerTolerance
            && abs(frame.midY - target.midY) <= centerTolerance
    }

    // MARK: - Accessibility 读取 / 写入

    /// 当前焦点窗口（供 `AdaptiveCenterManager` 复用）。
    ///
    /// miss / fallback 日志限频 5s：#01-1 的轮询每轮都会调进来，通用控制桥接
    /// 会话活跃期间 systemwide 查询持续失败，不限频会把诊断镜像刷成 20MB+（2026-12-05
    /// 实测 23.5 万行 fallback），淹没其它诊断信号。
    private static var lastFocusedWindowLogAt = Date.distantPast

    private static func focusedWindowDiag(_ message: String) {
        let now = Date()
        guard now.timeIntervalSince(lastFocusedWindowLogAt) > 5 else { return }
        lastFocusedWindowLogAt = now
        Diag.log(message)
    }

    static func focusedWindow() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var appRef: CFTypeRef?
        let systemErr = AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &appRef)
        if systemErr == .success, let appRef {
            let appElement = appRef as! AXUIElement
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
               let winRef {
                return (winRef as! AXUIElement)
            }
        }

        // 兜底：通用控制（com.apple.universalcontrol）等系统桥接进程会话活跃期间，
        // systemwide「焦点应用」查询可能持续返回 cannotComplete（-25204），上面的主链路
        // 整体失效，点击会静默无反应。此时改用 NSWorkspace 的前台应用拿焦点窗口——
        // 前台是正常 App 时这条链路通常完好（前台是桥接进程本身时仍拿不到，视为无窗口）。
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        var frontWinRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &frontWinRef) == .success,
              let frontWinRef else {
            focusedWindowDiag("focusedWindow miss: systemwide err=\(systemErr.rawValue), front=\(front.bundleIdentifier ?? "?") 无焦点窗口")
            return nil
        }
        focusedWindowDiag("focusedWindow fallback: systemwide err=\(systemErr.rawValue), 经前台应用 \(front.bundleIdentifier ?? "?") 命中")
        return (frontWinRef as! AXUIElement)
    }

    /// 系统级临时浮层判据（#01-1 自适应居中与 #01-3 激活对齐共用）。
    /// 空格预览文件时 Quick Look 面板会成为 Finder 的 AX 焦点窗口，尺寸随图片比例变化
    /// （实测 470×891 / 732×891），若参与激活对齐或记忆采样，会被误当成 Finder 的
    /// 用户布局而触发「窗口复位」。Finder 主窗口本身是 AXMain=true 的标准窗口，
    /// 因此「Finder 下非主窗口」这条只挡预览面板，不影响真实 Finder 窗口。
    static func isSystemOverlay(_ window: AXUIElement) -> Bool {
        var subroleRef: CFTypeRef?
        let subrole = (AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subroleRef) == .success)
            ? (subroleRef as? String ?? "") : ""
        // 实测空格预览面板的子角色就是 "Quick Look"（归属 com.apple.finder、标题「快速查看」），
        // 与 AXSystemDialog 一样属于系统浮层。
        if subrole == "AXSystemDialog" || subrole == "Quick Look" { return true }

        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let app = NSRunningApplication(processIdentifier: pid) else { return false }
        let id = app.bundleIdentifier?.lowercased() ?? ""
        let name = app.localizedName?.lowercased() ?? ""
        if id.contains("quicklook") || id.contains("qlpreview")
            || name.contains("quicklook") || name.contains("快速预览") {
            return true
        }
        if app.activationPolicy != .regular,
           let path = app.bundleURL?.path, path.hasPrefix("/System/") {
            return true
        }
        if id == "com.apple.finder" {
            var mainRef: CFTypeRef?
            let isMain = (AXUIElementCopyAttributeValue(window, kAXMainAttribute as CFString, &mainRef) == .success)
                ? (mainRef as? Bool ?? true) : true
            if !isMain { return true }
        }
        return false
    }

    /// 读取窗口的「判定用」帧（Cocoa 坐标）：优先 CG 渲染帧（真实呈现——AX 回读可能停在
    /// 「请求值」，见 `adjustCurrentWindow` 注释），拿不到退回 AX 帧。
    /// #01-2 点击复位与 #01-3 激活对齐共用同一判定基准。
    static func judgingFrame(_ window: AXUIElement) -> CGRect? {
        Diag.cgRenderedFrame(for: window).map(flipY) ?? getFrame(window)
    }

    /// 读取窗口帧，返回 Cocoa 坐标（左下原点）；供 `AdaptiveCenterManager` 复用。
    static func getFrame(_ window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef as! AXValue?,
              let sizeVal = sizeRef as! AXValue? else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posVal, .cgPoint, &point)
        AXValueGetValue(sizeVal, .cgSize, &size)
        // Accessibility 坐标为左上原点、y 向下；转换为 Cocoa 坐标再计算。
        return flipY(CGRect(origin: point, size: size))
    }

    private static func setFrame(_ window: AXUIElement, _ cocoaRect: CGRect) {
        let ax = flipY(cocoaRect)
        var point = ax.origin
        var size = ax.size
        let posVal = AXValueCreate(.cgPoint, &point)
        let sizeVal = AXValueCreate(.cgSize, &size)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal! as CFTypeRef)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal! as CFTypeRef)
    }

    /// 只写位置、保持窗口当前尺寸不变（避免再次触发尺寸夹断），供 `AdaptiveCenterManager` 复用。
    /// 传进来的矩形仅用其 origin 与 size 做 Cocoa -> AX 的 y 翻转。
    static func setPosition(_ window: AXUIElement, _ cocoaRect: CGRect) {
        var point = flipY(cocoaRect).origin
        let posVal = AXValueCreate(.cgPoint, &point)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal! as CFTypeRef)
    }

    /// 轮询回读窗口帧，直到连续两次读数一致（几何落定）或超时，返回末次读数。
    ///
    /// 部分 App（企业微信等）收到 AXSize 写入后自带收窄 / 展开动画，写入返回的瞬间
    /// 立即回读拿到的是**动画中间帧**：用它做收尾居中会把窗口摆偏，用它记忆
    /// 「有效布局帧」会记错该 App 实际能达到的最小宽度，下一次「已摆正」判定照样失配。
    /// 这里以 `interval` 为间隔反复读，连续两次一致（容差 0.5pt）视为落定；
    /// 最长等 `timeout`，超时返回当时的末次读数。
    /// App 帧本来就稳定时，第一对读数即相等，额外开销只有一次 `interval`。
    /// - Note: 同步阻塞，最长 `timeout` 秒；只在点击复位 / 摆正这类显式动作路径上调用，
    ///   不要放进轮询等常驻循环。
    static func readStableFrame(_ window: AXUIElement,
                                timeout: TimeInterval = 0.8,
                                interval: TimeInterval = 0.025) -> CGRect? {
        guard let first = getFrame(window) else { return nil }
        var last = first
        var reads: [String] = []
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: interval)
            guard let current = getFrame(window) else { return last }
            if reads.count < 10 { reads.append("w=\(String(format: "%.0f", current.width))") }
            if abs(current.origin.x - last.origin.x) <= 0.5,
               abs(current.origin.y - last.origin.y) <= 0.5,
               abs(current.width - last.width) <= 0.5,
               abs(current.height - last.height) <= 0.5 {
                Diag.log("stableFrame reads=\(reads.count) [\(reads.joined(separator: ","))] -> \(current)")
                return current
            }
            last = current
        }
        Diag.log("stableFrame TIMEOUT reads=\(reads.count) [\(reads.joined(separator: ","))] last=\(last)")
        return last
    }

    /// 一次性写入完整目标帧（位置 + 尺寸）并做收尾居中兜底；供 `AdaptiveCenterManager`
    /// 的「首次激活按记忆模式摆正」使用，返回摆正后系统实际呈现的帧。
    ///
    /// 与手动复位共用 `recenterAfterAdjust`：App 夹断尺寸（固定宽度、最大尺寸上限等）时，
    /// 窗口仍会以系统实际给出的尺寸居中，不会停在按目标宽度算出的错误 x 上。
    /// 提供 `mode` / `bundleID` 时，写入完成后回读实际帧并记忆为该模式的有效布局，
    /// 与手动复位共用同一份基准（见 `adjustCurrentWindow` 的有效帧比对）。
    @discardableResult
    static func applyLayout(_ window: AXUIElement, to target: CGRect,
                            mode: WindowMode? = nil, bundleID: String? = nil) -> CGRect {
        setFrame(window, target)
        recenterAfterAdjust(window, target: target)
        // 用稳定帧记忆 / 返回：App 自带动画时，立即回读是中间帧，会记错有效布局。
        let settled = readStableFrame(window) ?? target
        if let mode, let bundleID {
            logEffectiveComparison(window, axStable: settled)
            Preferences.setEffectiveFrame(refinedEffectiveFrame(window, axFrame: settled),
                                          mode: mode, for: bundleID)
        }
        return settled
    }

    /// 记忆「有效布局帧」前的修正：AX 回读可能停留在「请求值」（位置失真，见
    /// `adjustCurrentWindow` 的 CG 帧说明）。CG 渲染帧的宽高与 AX 帧一致（≤2pt）时
    /// 采纳 CG 的位置（真实呈现）；尺寸不一致说明 CG 匹配到了别的窗口 / 语义特殊，
    /// 退回 AX 帧，保持既有行为。
    private static func refinedEffectiveFrame(_ window: AXUIElement, axFrame: CGRect) -> CGRect {
        guard let cg = Diag.cgRenderedFrame(for: window).map(flipY),
              abs(cg.width - axFrame.width) <= 2,
              abs(cg.height - axFrame.height) <= 2 else { return axFrame }
        return cg
    }

    /// 记忆有效布局帧前的诊断对照：AX 回读 vs CoreGraphics 实际渲染帧。
    /// 宽度差 > 2pt 说明 AX 回读的是「App 接受的请求值」而非屏幕真实呈现值，
    /// 此时按 AX 记忆的有效布局帧必然失真（企业微信 IKTTJ7 残留的头号嫌疑）。
    private static func logEffectiveComparison(_ window: AXUIElement, axStable: CGRect) {
        let cg = Diag.cgRenderedFrame(for: window)
        let gap = cg.map { abs($0.width - axStable.width) } ?? -1
        Diag.log("effective ax=\(axStable) cg=\(cg.map { "\($0)" } ?? "nil") "
            + "widthGap=\(String(format: "%.0f", gap))\(gap > 2 ? "  << AX 回读与实际渲染不符" : "")")
    }

    // MARK: - 收尾强制居中（兜底）

    /// 调整完成后的兜底：**不判断窗口尺寸能否自由拉伸**，一律再按实际尺寸把窗口摆到居中位置。
    ///
    /// 锚点是「目标布局的中心」：`(target.midX, target.midY)`，窗口保持系统实际给出的尺寸。
    /// 这样对三种布局都成立：宽模式 / 窄模式以可见区中心为锚，竖屏统一全宽布局以屏幕中心为锚。
    ///
    /// 幂等：若尺寸完全按目标生效，算出的帧与目标帧一模一样，正常窗口零副作用；
    /// 若系统 / App 忽略了尺寸请求（固定宽度、最大尺寸上限、台前调度夹断等），
    /// 窗口就会以它真正的尺寸居中，而不是停在按目标宽度算出的错误 x 上。
    /// 只写位置、不改尺寸，避免再次触发尺寸夹断。
    private static func recenterAfterAdjust(_ window: AXUIElement, target: CGRect) {
        // 用稳定帧做居中：App 自带收窄 / 展开动画时，立即回读是中间帧，
        // 按它算出的居中位置在动画落定后必然偏移（缝隙类问题的另一来源）。
        guard let actual = readStableFrame(window) else { return }
        recenterToActual(window: window, actual: actual, target: target)
    }

    /// 按「系统实际呈现的尺寸」把窗口摆到目标中心，只写位置、不改尺寸。
    /// 与 `recenterAfterAdjust` 的区别：actual 由调用方给出，本函数**不回读、不 sleep**，
    /// 供动画 / 一次性写入的收尾路径使用，避免同步阻塞主线程造成卡顿。
    private static func recenterToActual(window: AXUIElement, actual: CGRect, target: CGRect) {
        let centered = CGRect(x: target.midX - actual.width / 2,
                              y: target.midY - actual.height / 2,
                              width: actual.width,
                              height: actual.height)
        // 位置本来就居中时不再写，避免无意义的 AX 调用。
        guard abs(centered.origin.x - actual.origin.x) > 1
                || abs(centered.origin.y - actual.origin.y) > 1 else { return }
        setPosition(window, centered)
    }

    // MARK: - 平滑变化（逐帧动画）

    /// displayLink 的回调载体。macOS 上 `CADisplayLink` 只能由 `NSScreen.displayLink` 创建，
    /// 需要一个 NSObject 承载 selector；它同时持有动画闭包，避免被释放。
    private final class DisplayLinkTarget: NSObject {
        var onTick: ((CADisplayLink) -> Void)?
        @objc func tick(_ link: CADisplayLink) { onTick?(link) }
    }

    /// #01-2 窗口几何的「目标 / 实际」状态机 + 独立推进器（chaser）。
    ///
    /// 模型（与 #02-1 亮度控制同构）：
    /// - `targetAX`（目标）：菜单栏触发时一次性定义，chaser 运行期间**只读不变**。
    /// - `actualAX`（实际）：chaser 独占推进的当前帧，每个 tick 向目标逼近，写入 AX。
    /// - chaser **只在变换期间存在**：displayLink 每帧推进一次实际帧；实际帧追上目标后
    ///   立即 `invalidate` 并清空全部引用，不占后台资源，直到下一次触发重新创建。
    ///
    /// 所有几何量在启动时一次性算好（AX 坐标），chaser 内不读屏幕、不翻转坐标、不分配 Timer。
    private final class FrameChaser {
        let window: AXUIElement
        /// 写专用元素：指向同一个窗口、但独立持有超时（见 `setTarget`）。
        /// 逐帧写入只走它，卡在目标 App 一次最多 20ms；读仍走 `window`（默认超时，保证可靠）。
        let writer: AXUIElement
        /// 起点帧（AX 坐标），只在计算进度时用，不随时间变。
        let startAX: CGRect
        /// 目标状态：由触发者定义，chaser 推进期间不变。
        let targetAX: CGRect
        /// 实际状态：chaser 独占更新，每 tick 向 targetAX 逼近（初值 = startAX）。
        var actualAX: CGRect
        /// 目标布局中心（AX 坐标）。推进公式用「尺寸收敛到中心」而非独立插 x/y，
        /// 见 `chase` 注释。
        let targetCenterAX: CGPoint
        /// 起点中心与目标中心重合（≤2pt）时位置由中心严格推导、尺寸与位置交替写入：
        /// 宽窄模式切换（天气等）属此类，每帧只发一条同步 AX IPC、中心零漂移。
        let centerLocked: Bool
        /// 目标帧（Cocoa 坐标），终帧同步写入用。
        let targetCocoa: CGRect
        /// 用户定义步长（单位 pt）：中心锁定分支 size 每帧推进 stepPt（宽度总变化 = stepPt）；
        /// 非锁定分支 size 每帧 stepPt、position 每帧至多 2×stepPt（平移段提速，见 chase）。
        /// 一次变换期间锁定。
        let stepPt: CGFloat
        /// 到位后回调，参数是系统实际呈现的稳定帧（供记忆有效布局）。
        let onFinish: ((CGRect) -> Void)?
        /// displayLink 的 selector 载体。命名避开「目标状态」语义，防止混淆。
        let linkTarget = DisplayLinkTarget()
        var link: CADisplayLink?
        var lastWriteAt: CFTimeInterval = 0  // 上次实际写入的时刻（写频上限）
        var lastPosition: CGPoint?           // 上一帧写入的位置（子像素，独立去重）
        var lastSize: CGSize?                // 上一帧写入的尺寸（子像素，独立去重）
        var tickCount = 0                    // 有效推进帧计数（诊断用）

        init(window: AXUIElement, writer: AXUIElement, from: CGRect, to: CGRect,
             stepPt: CGFloat, onFinish: ((CGRect) -> Void)?) {
            self.window = window
            self.writer = writer
            // 坐标翻转与屏幕读取只做一次；chaser 期间全程在 AX 坐标系推进。
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            func toAXCoords(_ r: CGRect) -> CGRect {
                CGRect(x: r.origin.x, y: primaryHeight - (r.origin.y + r.height),
                       width: r.width, height: r.height)
            }
            let targetFrameAX = toAXCoords(to)
            self.startAX = toAXCoords(from)
            self.targetAX = targetFrameAX
            self.actualAX = toAXCoords(from)
            self.targetCenterAX = CGPoint(x: targetFrameAX.midX, y: targetFrameAX.midY)
            self.centerLocked = abs(self.startAX.midX - targetFrameAX.midX) <= 2
                && abs(self.startAX.midY - targetFrameAX.midY) <= 2
            self.targetCocoa = to
            self.stepPt = stepPt
            self.onFinish = onFinish
        }

        /// 彻底停止 chaser：displayLink 失效 + 引用清空，此后无任何后台活动（回调也不再触发）。
        func stop() {
            link?.invalidate()
            link = nil
            linkTarget.onTick = nil
        }
    }

    /// 当前 chaser（内含「目标 / 实际」状态）。非 nil = 正在变换；到位后置 nil 彻底释放。
    /// 中途再次触发时先 `finishActiveChaser()` 把实际帧跳到目标，再判定布局，避免中间帧污染。
    private static var activeChaser: FrameChaser?

    /// 对外暴露当前「目标 / 实际」几何（AX 坐标），供诊断日志核对 chaser 是否按预期推进。
    /// 无 chaser 时返回 nil——变换结束后不保留任何常驻状态，符合「不占后台资源」要求。
    static func chaserState() -> (target: CGRect, actual: CGRect)? {
        guard let chaser = activeChaser else { return nil }
        return (chaser.targetAX, chaser.actualAX)
    }

    /// 按开关决定立即设置还是平滑过渡；两种方式到位后都强制做一次收尾居中（兜底）。
    /// - Parameters:
    ///   - mode / bundleID: 提供时，布局到位（含收尾居中）后回读系统实际呈现的帧，
    ///     记忆为该 App 在该模式下的有效布局，供下一次「已摆正」判定兜底
    ///     （App 夹断尺寸时目标帧永远不可达）。
    /// internal：#01-3 激活对齐（`ReopenRealignment`）复用同一条写入链路（平滑 / 瞬移 + 收尾居中 + 记忆更新）。
    /// - Returns: `false` = 因为「帧还在动」主动放弃了这次写入（调用方应稍后重试）；
    ///   `true` = 已处理（含「本来就已到位、无需写入」的情况）。
    @discardableResult
    static func applyFrame(_ window: AXUIElement, from: CGRect, to: CGRect,
                                   mode: WindowMode? = nil, bundleID: String? = nil) -> Bool {
        // 门禁（2026-12-08 修正）：**帧没落定就完全不做探测**。
        // 冷启动 / 从 Dock 打开 App 时窗口还在系统开窗动画里（实测「设置」741×960 →
        // 740×959），而下面的 ±1pt 探测只能在 0.12s 内回读尺寸：动画自己走到 ±1pt 的
        // 那一刻，探测会把它当成「App 接受了 ±1pt 拉伸」→ 误判该轴可拉伸 → 把固定宽度
        // 的窗口按目标 x 拽过去再被 recenterToActual 弹回，肉眼就是「打开时往左跳一下」。
        // 帧不稳定时直接返回 false，交给调用方下一次重试（#01-3 有 8 次重试窗口）。
        guard isFrameSettled(window, expected: from) else {
            Diag.log("applyFrame skip: 帧仍在变化(\(from))，等落定后重试")
            return false
        }
        // 按轴独立探测（2026-12-08 用户要求）：横向 / 纵向分别判断能否拉伸。
        // 某轴拉不动（如「设置」类 App 宽度固定）就把该轴的「尺寸 + 位置」都写回
        // from 的当前值——既不拉伸、也不平移，避免把固定宽窗口拽到目标 x 造成挪位；
        // 另一轴照常铺满。两轴都拉不动才整体跳过（对话框、安装器等固定尺寸窗口）。
        // 裁剪目标帧后透传给下游：setFrame / setTarget / recenterToActual 都基于它，
        // 固定轴的收尾居中自然以 from 为锚，不会再被挪走。
        let axes = resizableAxes(window, frame: from)
        guard axes.horizontal || axes.vertical else { return true }
        // 内容约束窗口（宽高比锁定）走等比路径：写非等比尺寸时 App 会把另一轴联动缩放，
        // 按轴裁剪对它毫无意义（两轴探测都算「可拉伸」，裁了也不生效）。目标直接换成等比
        // 放大帧——宽度先到目标 / 高度先顶满可见区，先碰到哪个就在哪停（见 `aspectFit`）。
        // 这次判定用本次探测结论，因此判定出来的第一次写入就是正确的等比帧。
        var resolvedTo = axes.aspectLocked ? aspectFit(from: from, to: to) : to
        if !axes.aspectLocked {
            if !axes.horizontal {
                resolvedTo.origin.x = from.origin.x
                resolvedTo.size.width = from.size.width
            }
            if !axes.vertical {
                resolvedTo.origin.y = from.origin.y
                resolvedTo.size.height = from.size.height
            }
        }
        Diag.log("resize axes app=\(mode.map { "\($0.rawValue)" } ?? "-") "
            + "h=\(axes.horizontal) v=\(axes.vertical) aspectLocked=\(axes.aspectLocked) "
            + "from=\(from) target=\(to) resolved=\(resolvedTo)")
        // 把探测结论缓存给 #01-1 / #01-3：固定宽度窗口的居中毫无意义、宽高比锁定的窗口
        // 只能用等比目标。只在本函数真的探测过时才更新（这是探测的唯一来源）。
        if let bundleID {
            Preferences.setHorizontallyFixed(!axes.horizontal, for: bundleID)
            Preferences.setAspectLocked(axes.aspectLocked, for: bundleID)
        }
        // 裁剪后与当前帧已无实质差别（< 2pt）就不写：固定宽度窗口每次激活都会走到这里，
        // 白白起一次 chaser 只会带来无意义的写入抖动。
        if isSameLayout(resolvedTo, from, tolerance: 2) {
            Diag.log("applyFrame no-op: 裁剪后已与当前帧一致(\(resolvedTo))")
            return true
        }
        let rememberEffective: (CGRect) -> Void = { actual in
            let settled = restoreHorizontalIfRefused(window, from: from, target: resolvedTo, actual: actual)
            guard let mode, let bundleID else { return }
            logEffectiveComparison(window, axStable: settled)
            Preferences.setEffectiveFrame(refinedEffectiveFrame(window, axFrame: settled),
                                          mode: mode, for: bundleID)
        }
        if Preferences.smoothAnimation {
            setTarget(window, from: from, to: resolvedTo,
                      stepPt: CGFloat(Preferences.animationStepPt),
                      onFinish: rememberEffective)
        } else {
            setFrame(window, resolvedTo)
            let settled = readStableFrame(window) ?? resolvedTo
            let fixed = restoreHorizontalIfRefused(window, from: from, target: resolvedTo, actual: settled)
            recenterToActual(window: window, actual: fixed, target: resolvedTo)
            rememberEffective(fixed)
        }
        return true
    }

    /// 帧是否已落定：连续两次读数（间隔 60ms）四项几何都在 0.5pt 内。
    /// 只为「探测 / 写入」这类显式动作做前置校验，不进轮询；最坏多花 60ms。
    private static func isFrameSettled(_ window: AXUIElement, expected: CGRect) -> Bool {
        guard let a = getFrame(window) else { return false }
        Thread.sleep(forTimeInterval: 0.06)
        guard let b = getFrame(window) else { return false }
        let stableAgainstEachOther = abs(a.origin.x - b.origin.x) <= 0.5
            && abs(a.origin.y - b.origin.y) <= 0.5
            && abs(a.width - b.width) <= 0.5
            && abs(a.height - b.height) <= 0.5
        // 还要与调用方拿到的帧一致，防止「刚被别的链路改过」时用旧帧当基准。
        let stableAgainstExpected = abs(a.origin.x - expected.origin.x) <= 1
            && abs(a.origin.y - expected.origin.y) <= 1
            && abs(a.width - expected.width) <= 1
            && abs(a.height - expected.height) <= 1
        return stableAgainstEachOther && stableAgainstExpected
    }

    /// 两个布局是否已无实质差别（尺寸与位置都在 tolerance 内）。
    private static func isSameLayout(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    /// 兜底：目标明确要求横向变化、App 实际却一点没变宽 ⇒ 它根本没接受横向拉伸。
    /// 此时绝不能把窗口留在「按目标宽度算出来的 x」上（那正是固定宽度窗口被拽偏的成因）。
    /// 把 x 还原成 from 的 x，尺寸 / y 保持系统实际给出的值（纵向可能已正常铺满）。
    /// 探测误判（App 的 AX 写入动画 > 120ms、或窗口自己还在动）时由这一步收拾残局。
    private static func restoreHorizontalIfRefused(_ window: AXUIElement, from: CGRect,
                                                   target: CGRect, actual: CGRect) -> CGRect {
        guard abs(target.width - from.width) > 4,      // 本来就要横向变化
              abs(actual.width - from.width) <= 2,      // 实际宽度几乎没动
              abs(actual.origin.x - from.origin.x) > 2  // 但 x 被拽走了
        else { return actual }
        let restored = CGRect(x: from.origin.x, y: actual.origin.y,
                              width: actual.width, height: actual.height)
        setPosition(window, restored)
        Diag.log("applyFrame 横向被拒 → x 还原 \(from.origin.x)（actual=\(actual) target=\(target)）")
        return restored
    }

    /// 两轴各自的可拉伸性（2026-12-08 用户要求：横向纵向分别识别）。
    private struct ResizableAxes {
        let horizontal: Bool
        let vertical: Bool
        /// 探测到「目标轴一动、另一轴跟着同向动」= 该窗口按宽高比锁定（内容约束窗口）。
        /// 这类窗口不能硬拉，只能等比放大，见 `aspectFit`。
        let aspectLocked: Bool
    }

    /// 按轴探测窗口能否拉伸（2026-12-08，替代旧 `canResize` 的整窗一刀切）。
    /// 横向只写宽度（高度保持原值）、纵向只写高度（宽度保持原值），各自做 ±4pt 双向
    /// 探测：先 +4 无变化再 -4——停在自身最大尺寸时 +4 被夹断（但 -4 能动），最小尺寸
    /// 反之，双向互补盲区。这样「设置」类宽度固定但高度可变的窗口横向判不可拉伸、
    /// 纵向判可拉伸，applyFrame 就只做纵向铺满、横向原样，不再把它横向挪位。
    /// 每轴探测后都写回该轴原尺寸，残留不影响后续动画起点。
    /// - ⚠️ 步长为什么是 4 而不是 1：AX 上报的帧是整数化的，真实 740.5 报成 741；此时
    ///   写 742 / 740 都能"对上"（740 就是真实宽度），固定宽度窗口会被误判成可拉伸 →
    ///   把它的 x 拽向目标位置，用户看到「打开设置 App 往左飘一下」。
    /// - 极端局限：某轴恰好停在最小或最大尺寸且 App 拒绝该轴两个方向的写入时会误判
    ///   为不可拉伸（只保守地不动该轴，不会拉歪）；App 处理 AX 写入动画超 120ms 也会误判
    ///   （此时由 applyFrame 的「横向被拒就还原 x」兜底）。
    /// - 窗口还在系统开窗动画里时，动画自己走到探测步长会被误当成「接受拉伸」——所以
    ///   调用方 applyFrame 会先用 `isFrameSettled` 挡住不稳定帧，绝不带着动画探测。
    private static func resizableAxes(_ window: AXUIElement, frame: CGRect) -> ResizableAxes {
        let horizontal = probeAxis(window, frame: frame, axis: .horizontal)
        let vertical = probeAxis(window, frame: frame, axis: .vertical)
        return ResizableAxes(horizontal: horizontal.resizable,
                             vertical: vertical.resizable,
                             aspectLocked: horizontal.coupled || vertical.coupled)
    }

    private enum ProbeAxis { case horizontal, vertical }

    /// 单轴探测结果：该轴能否拉伸，以及写入时另一轴是否被联动（宽高比锁定的指纹）。
    private struct ProbeResult {
        let resizable: Bool
        let coupled: Bool
    }

    /// 探测步长（pt）。**必须显著大于 1**：AX 上报的窗口帧是整数化后的值，真实尺寸
    /// 740.5 会被报成 741；此时写 ±1pt（742 / 740）回读都能"对上"，因为 740 就是真实宽度。
    /// 于是固定宽度的窗口被判成可拉伸 → 后续把它的 x 拽向目标位置，肉眼就是
    /// 「打开设置 App 往左飘一下」。4pt 能压过这种整数化误差（误差上界 0.5pt）。
    /// 代价：在真正可拉伸的窗口上会有一次 4pt 的宽度 / 高度抖动，只在显式动作路径发生（可接受）。
    private static let probeDelta: CGFloat = 4

    /// 单轴 ±4pt 双向探测。只改目标轴的尺寸，另一轴保持原值；回读时同时看两轴：
    /// 目标轴变了 = 该轴可拉伸；**另一轴也跟着同向变了** = 这个窗口在按宽高比联动缩放
    /// （内容约束窗口，实测 QuickTime 写 483×955 实得 483×858），交给 `aspectFit` 走等比路径。
    /// - ⚠️ 探测写入必须「位置 + 尺寸一起写」（2026-12-13）：有些 App（实测 WorkBuddy）拒绝
    ///   「只写 AXSize、位置不动」的写入，却接受「位置 + 尺寸一次写入」（真实 `setFrame` 即如此）。
    ///   只写尺寸会让这类窗口纵向被误判为「固定」，applyFrame 把目标高度裁回当前值 →
    ///   点复位表现「左右收了、上下没动」。位置按探测后尺寸翻转、保持下沿锚定，探测完立即写回原帧。
    private static func probeAxis(_ window: AXUIElement, frame: CGRect, axis: ProbeAxis) -> ProbeResult {
        let axOrigin = flipY(frame).origin
        let original = flipY(frame).size
        for delta in [probeDelta, -probeDelta] {
            var probed = original
            if axis == .horizontal { probed.width += delta } else { probed.height += delta }
            guard let probeVal = AXValueCreate(.cgSize, &probed) else {
                return ProbeResult(resizable: true, coupled: false)
            }
            // 位置 + 尺寸一起写（先 position 后 size，与 setFrame 一致）。
            // 位置必须按「探测后的尺寸」翻转——保持窗口下沿（Cocoa origin.y）锚定不动：
            // WorkBuddy 这类窗口把下沿钉在 Dock 上沿，若沿用原尺寸的 AX 原点，下沿会被
            // 挪动 delta → 写入被拒 → 误判该轴固定（实测 ±4pt 全部失败）。
            let probeAX = flipY(CGRect(origin: frame.origin, size: probed))
            var pos = probeAX.origin
            let probePos = AXValueCreate(.cgPoint, &pos)
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, probePos! as CFTypeRef)
            guard AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, probeVal) == .success else {
                // 该方向写入被拒（固定尺寸或被夹断），试另一方向。
                continue
            }
            let target = axis == .horizontal ? probed.width : probed.height
            let origin = axis == .horizontal ? original.width : original.height
            let otherOrigin = axis == .horizontal ? original.height : original.width
            var result = ProbeResult(resizable: false, coupled: false)
            let deadline = Date().addingTimeInterval(0.12)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
                if let current = getFrame(window) {
                    let actual = axis == .horizontal ? current.width : current.height
                    if abs(actual - target) <= 0.5 {
                        let other = axis == .horizontal ? current.height : current.width
                        let moved = other - otherOrigin
                        // 阈值 1.5pt：AX 尺寸整数化误差上界 0.5pt，而普通窗口写宽度时
                        // 高度纹丝不动。要求同向变化，排除「App 自己顺手改另一轴」的杂音。
                        result = ProbeResult(resizable: true,
                                             coupled: abs(moved) > 1.5 && moved * (target - origin) > 0)
                        break
                    }
                }
            }
            // 无论结果都写回原尺寸：清掉探测残留；不可拉伸时写入本就被夹回，无副作用。
            // 同样位置 + 尺寸一起写——否则只写尺寸对这类 App 会被拒，残留的 ±4pt 清不掉。
            var restore = original
            var restorePos = axOrigin
            if let origVal = AXValueCreate(.cgSize, &restore),
               let origPos = AXValueCreate(.cgPoint, &restorePos) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, origPos as CFTypeRef)
                AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, origVal)
            }
            if result.resizable { return result }
            Diag.log("resize probe \(axis == .horizontal ? "X" : "Y"): \(delta > 0 ? "+" : "-")\(Int(abs(delta)))pt 未生效，试另一方向")
        }
        Diag.log("resize probe \(axis == .horizontal ? "X" : "Y"): ±\(Int(probeDelta))pt 双向均未生效，该轴固定")
        return ProbeResult(resizable: false, coupled: false)
    }

    /// 若上一次变换尚未结束，立即把「实际」跳到「目标」并停掉 chaser。
    /// 这样随后读到的帧是完整的目标布局，「是否已在目标」的判定不会被中间帧干扰。
    private static func finishActiveChaser() {
        guard let chaser = activeChaser else { return }
        chaser.stop()
        activeChaser = nil
        setFrame(chaser.window, chaser.targetCocoa)
        // 收尾只读一帧（不 sleep 轮询）：这里只是为了让下一次布局判定拿到完整帧，
        // 阻塞 0.8s 换「更稳的读数」不值得，而且会在快速连点时卡住主线程。
        let settled = getFrame(chaser.window) ?? chaser.targetCocoa
        // App 夹断尺寸时窗口停在按目标宽度算出的 x 上（中心偏移），按实际尺寸收居中，
        // 与 finishChasing 对齐；否则快速连点后窗口歪着、下一次判定直接走 reposition。
        recenterToActual(window: chaser.window, actual: settled, target: chaser.targetCocoa)
        chaser.onFinish?(settled)
    }

    /// 为逐帧写入创建一个低超时（20ms）的「写专用元素」，#01-2 FrameChaser 与 #01-1 PositionChaser 共用。
    ///
    /// 根治卡顿的核心：AX 写入是同步跨进程 IPC，元素默认继承全局消息超时（可达数秒）；目标 App
    /// 主线程一忙，逐帧写入就会拖住 displayLink 的 tick，帧间隔忽长忽短。按 SDK 头文件语义，
    /// 超时只作用于单个元素实例（"not for other accessibility objects that are equal to it"），
    /// 且必须为正数（0 = 回退全局）。因此新建一个指向同一窗口的独立元素，超时压到 20ms（约一帧）：
    /// 写入发出即走、错误码忽略，消息仍会送达目标 App 执行；原 `window` 不受影响，读路径可靠。
    /// 安全校验：候选元素必须与原窗口帧一致（容差 1pt），防止焦点切换期间写错窗口；失败则回退原元素。
    private static func makeLowTimeoutWriter(_ window: AXUIElement) -> AXUIElement {
        var writer = window
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let original = getFrame(window) else { return writer }
        let app = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { return writer }
        let candidate = winRef as! AXUIElement
        guard let cFrame = getFrame(candidate),
              abs(cFrame.origin.x - original.origin.x) <= 1,
              abs(cFrame.origin.y - original.origin.y) <= 1,
              abs(cFrame.width - original.width) <= 1,
              abs(cFrame.height - original.height) <= 1 else { return writer }
        if AXUIElementSetMessagingTimeout(candidate, 0.02) == .success {
            writer = candidate
        }
        return writer
    }

    /// 触发一次变换：**只定义目标 + 每帧步长**，启动 chaser 去推进「实际」，触发者不再管逐帧细节。
    ///
    /// chaser 与屏幕刷新同步（displayLink，非固定 Timer——Timer 会被 RunLoop 合并丢帧）。
    /// 每个有效帧把「实际」朝「目标」推进 `stepPt`（单位 pt，不是按时间插值），追上即销毁
    /// chaser（见 `finishChasing`），不占后台资源，直到下一次触发重新定义目标、新建 chaser。
    private static func setTarget(_ window: AXUIElement,
                                  from: CGRect,
                                  to: CGRect,
                                  stepPt: CGFloat,
                                  onFinish: ((CGRect) -> Void)? = nil) {
        finishActiveChaser()
        guard stepPt > 0, let screen = NSScreen.main ?? NSScreen.screens.first else {
            setFrame(window, to)
            let settled = getFrame(window) ?? to
            recenterToActual(window: window, actual: settled, target: to)
            onFinish?(settled)
            return
        }

        let writer = makeLowTimeoutWriter(window)
        let chaser = FrameChaser(window: window, writer: writer, from: from, to: to,
                                 stepPt: stepPt, onFinish: onFinish)
        Diag.log("frameChaser START from=\(from) to=\(to) step=\(stepPt) centerLocked=\(chaser.centerLocked) dist=(\(String(format: "%.0f", abs(to.width - from.width))), \(String(format: "%.0f", abs(to.height - from.height))))")
        chaser.linkTarget.onTick = { [weak chaser] link in
            guard let chaser else { return }
            WindowManager.chase(chaser, link)
        }
        let link = screen.displayLink(target: chaser.linkTarget,
                                      selector: #selector(DisplayLinkTarget.tick(_:)))
        chaser.link = link
        activeChaser = chaser
        link.add(to: .main, forMode: .common)
    }

    /// 缓出（ease-out）推进 `current` 朝 `target`：远端全速巡航（每帧 `step` pt），
    /// 只在最后 1/4 步长的收尾区内按剩余距离的 1/2 衰减 → 柔和减速着陆；
    /// 剩余不足 1pt 时吸附到目标并标记到位。
    ///
    /// 收尾区必须远小于步长（2026-12-24 修正）：旧实现用 `dist < step` 作收尾区，
    /// 而 #01-2 给 position 的步长是 size 的 2 倍（200pt vs 100pt），导致位置在距目标
    /// 200pt 就提前进入 1/4 衰减（每帧仅 ~12pt），追不上尺寸每帧右移 50pt 的目标中心 →
    /// 窗口中心先漂 ~130pt，再用 20 帧慢慢磨回来（天气 App 实测 28 帧 / 2s，后半程几乎不动）。
    /// 收尾区收紧到 step/4、衰减 1/2 后，同一变换约 13 帧完成、中心漂移 ≤12pt。
    /// 仍不依赖时间：同一帧距下的轨迹只由剩余距离决定，跳帧不损失轨迹精度。
    /// 最小步长固定 1pt（用户约定）：减速段的下限，防止极近距离时一帧走不到、
    /// 又够不着吸附线的停滞。#01-2（FrameChaser）与 #01-1（PositionChaser）共用本函数。
    private static func advance(_ current: CGFloat, toward target: CGFloat,
                                step: CGFloat) -> (value: CGFloat, reached: Bool) {
        let diff = target - current
        let dist = abs(diff)
        if dist <= 1 { return (target, true) }            // 亚像素：吸附，避免无限逼近
        let easeZone = max(4, step * 0.25)
        let s = dist < easeZone ? max(1, dist * 0.5) : step
        if s >= dist { return (target, true) }
        return (current + (diff > 0 ? s : -s), false)
    }

    /// 线性等速推进：每帧固定走 `step` pt，剩余距离不足一步时直接吸附到目标。
    /// 用于中心锁定的宽窄切换（见 `chase`），速度全程恒定、无尾段 1pt 空转帧；
    /// #01-1 与非锁定场景仍用 `advance`。
    private static func linearStep(_ current: CGFloat, toward target: CGFloat,
                                   step: CGFloat) -> (value: CGFloat, reached: Bool) {
        let diff = target - current
        let dist = abs(diff)
        if dist <= step { return (target, true) }
        return (current + (diff > 0 ? step : -step), false)
    }

    /// chaser 的一个推进帧：每个有效帧把「实际」四条边各朝目标推进（`advance` 缓出模型：
    /// 远端 position 至多 2×stepPt、size 至多 stepPt——见 chase 内步长拆分注释，近端按剩余距离减速）→
    /// 去重写 AX → 四条边全部追上则收尾。
    ///
    /// 三层防抖：
    /// 1. **写频上限**：ProMotion 屏 displayLink 以 120Hz 回调，但目标 App 处理 AX 写入
    ///    的能力通常只有 ~60 条/秒，写多必积压。实际写入限制到 60 次/秒，多出来的 tick
    ///    直接跳过（不推进、不写）——步长按「有效帧」计，跳帧只是少走一步，不损失轨迹精度。
    /// 2. **位置向目标中心收敛**：位置目标取「目标中心 - 当前实际宽/高的一半」，随尺寸
    ///    同步推进。若 App 把宽度夹断到最小宽度（企业微信等），窗口仍是「窄着居中」而非
    ///    一路偏斜、结尾被收居中猛拽。尺寸先到位后该式收敛为固定目标位置，位置随后追上。
    /// 3. **独立去重**：位置 / 尺寸各自只在变化 >0.01pt 时才写，减少无意义的跨进程调用。
    private static func chase(_ chaser: FrameChaser, _ link: CADisplayLink) {
        // 写频上限：距上次实际写入不足 1/61 秒的 tick 直接跳过（见注释 1）。
        guard link.timestamp - chaser.lastWriteAt >= 1.0 / 61.0 else { return }
        chaser.lastWriteAt = link.timestamp

        // **中心锁定分支（2026-12-24）**：起点与终点中心重合时，位置由「目标中心 - 当前
        // 尺寸/2」严格推导；线性等速每帧走 `chaser.stepPt`（即设置里的步幅，最后不足一步
        // 直接吸附）。⚠️ 不要写死 10pt：曾硬编码 10pt 导致日志报 step=100、实际每帧只走
        // 10pt，用户无法通过设置调节速度（2026-12-24 修正）。
        // 拉伸与位置交替提交：偶数帧写 size、奇数帧写 position，每帧只发一条 AX IPC，
        // 两帧合成一次「对称收缩」，视觉上拉伸与移动穿插进行、不再先单边拉伸后整体归位。
        // 中心仅在 ±sizeStep/2 内微抖、不累积；终帧 setFrame 一次写全帧精确对齐。
        if chaser.centerLocked {
            let sizeStep = chaser.stepPt
            let wAdv = linearStep(chaser.actualAX.width, toward: chaser.targetAX.width, step: sizeStep)
            let hAdv = linearStep(chaser.actualAX.height, toward: chaser.targetAX.height, step: sizeStep)
            let w = wAdv.value, h = hAdv.value
            let x = chaser.targetCenterAX.x - w / 2
            let y = chaser.targetCenterAX.y - h / 2
            chaser.actualAX = CGRect(x: x, y: y, width: w, height: h)
            if chaser.tickCount % 2 == 0 {
                let sizeChanged = chaser.lastSize == nil
                    || abs(w - chaser.lastSize!.width) > 0.01
                    || abs(h - chaser.lastSize!.height) > 0.01
                if sizeChanged {
                    writeAXSize(chaser.writer, CGSize(width: w, height: h))
                    chaser.lastSize = CGSize(width: w, height: h)
                }
            } else {
                let point = CGPoint(x: x, y: y)
                let posChanged = chaser.lastPosition == nil
                    || abs(x - chaser.lastPosition!.x) > 0.01
                    || abs(y - chaser.lastPosition!.y) > 0.01
                if posChanged {
                    writeAXPosition(chaser.writer, point)
                    chaser.lastPosition = point
                }
            }
            chaser.tickCount += 1
            Diag.log("frameChaser frame=\(chaser.tickCount) t=\(String(format: "%.3f", link.timestamp)) actual=(\(String(format: "%.0f", x)), \(String(format: "%.0f", y)), \(String(format: "%.0f", w)), \(String(format: "%.0f", h)))")
            guard wAdv.reached && hAdv.reached else { return }
            Diag.log("frameChaser DONE after \(chaser.tickCount) frames")
            finishChasing(chaser)
            return
        }

        // **步长拆分（2026-12-03 用户试验参数）**：size 步长 = 用户定义步长（宽度每帧
        // 变化 stepPt，居中对称展开时每条缘各分 stepPt/2）；position 步长 = 2×用户步长
        // ——平移段（位置离目标远时）两缘同步、以 2×stepPt/帧 快速对齐，尺寸展开段
        // 放慢到一半，缩小左上/右下两缘的观感速度差。稳态下位置每帧只需走 stepPt/2
        // 跟随尺寸收敛，2× 上限让位置始终先到位、瞬态集中在平移阶段。
        let sizeStep = chaser.stepPt
        let posStep = chaser.stepPt * 2
        let wAdv = advance(chaser.actualAX.width, toward: chaser.targetAX.width, step: sizeStep)
        let hAdv = advance(chaser.actualAX.height, toward: chaser.targetAX.height, step: sizeStep)
        let w = wAdv.value, h = hAdv.value
        // 位置追赶：目标 = 目标中心 - 当前实际尺寸的一半（中心收敛，见注释 2）。
        let xAdv = advance(chaser.actualAX.origin.x,
                           toward: chaser.targetCenterAX.x - w / 2, step: posStep)
        let yAdv = advance(chaser.actualAX.origin.y,
                           toward: chaser.targetCenterAX.y - h / 2, step: posStep)
        let x = xAdv.value, y = yAdv.value
        chaser.actualAX = CGRect(x: x, y: y, width: w, height: h)

        let point = CGPoint(x: x, y: y)
        let sizeChanged = chaser.lastSize == nil
            || abs(w - chaser.lastSize!.width) > 0.01
            || abs(h - chaser.lastSize!.height) > 0.01
        let posChanged = chaser.lastPosition == nil
            || abs(x - chaser.lastPosition!.x) > 0.01
            || abs(y - chaser.lastPosition!.y) > 0.01

        // **固定「先 position 后 size」（2026-12-03 用户指定试验）**：AX 没有原子「写整帧」
        // API，两条独立 IPC 消息按到达顺序应用。先 position 时窗口先整体挪到本帧位置
        // （两缘同步平移），size 随后绕新左上锚点扩张（右/下缘再伸出去）——相比固定的
        // 「先 size」（右/下缘领先一拍），此顺序的瞬态方向相反，待实测对比。曾试过逐帧
        // 交替顺序来抵消偏差，用户改为固定此顺序验证观感。
        if posChanged {
            writeAXPosition(chaser.writer, point)
            chaser.lastPosition = point
        }
        if sizeChanged {
            writeAXSize(chaser.writer, CGSize(width: w, height: h))
            chaser.lastSize = CGSize(width: w, height: h)
        }
        chaser.tickCount += 1
        Diag.log("frameChaser frame=\(chaser.tickCount) t=\(String(format: "%.3f", link.timestamp)) actual=(\(String(format: "%.0f", x)), \(String(format: "%.0f", y)), \(String(format: "%.0f", w)), \(String(format: "%.0f", h)))")

        // 四条边（宽、高、x、y）全部追上才收尾。
        guard wAdv.reached && hAdv.reached && xAdv.reached && yAdv.reached else { return }
        Diag.log("frameChaser DONE after \(chaser.tickCount) frames")
        finishChasing(chaser)
    }

    /// 实际帧追上目标 → 停 chaser（displayLink 失效、引用清空、后台归零）→
    /// 终帧精确对齐 → 按实际尺寸收居中 → 回调。
    /// 读走 `window`（默认超时，可靠）；只读一帧、不 sleep 轮询——逐帧写入后系统已基本
    /// 落定，这里再等 0.8s 只会冻结主线程造成结尾卡顿，收益极小。
    private static func finishChasing(_ chaser: FrameChaser) {
        chaser.stop()
        activeChaser = nil
        // 写专用元素的超时只有 20ms，终帧必须用原元素同步写，保证真正落位。
        setFrame(chaser.window, chaser.targetCocoa)
        let settled = getFrame(chaser.window) ?? chaser.targetCocoa
        recenterToActual(window: chaser.window, actual: settled, target: chaser.targetCocoa)
        chaser.onFinish?(settled)
    }

    // MARK: - #01-1 离散居中的平滑推进（独立 chaser，与 #01-2 完全隔离）

    /// #01-1 离散居中（首次激活/跨屏/磁吸）专用的推进器：**只写位置、绝不写尺寸**。
    /// 与 #01-2 的 `FrameChaser` 是两套独立实例、独立生命周期——#01-2 的 finish 不会碰它，
    /// 反之亦然（用户反复强调 #01-1/#01-2 逻辑要拆干净）。模型与 #01-2 相同：触发时瞬间设定
    /// 目标位置，本 chaser 每帧把「实际位置」朝目标推进 stepPt（单位 pt），追上即停、后台归零。
    private final class PositionChaser {
        let window: AXUIElement
        let writer: AXUIElement
        /// 当前实际位置（AX 坐标），初值 = 触发时的窗口位置。
        var currentAX: CGPoint
        /// 目标位置（AX 坐标）：窗口保持原尺寸、中心对齐到目标锚点。
        let toOriginAX: CGPoint
        /// 目标 Cocoa 帧（保持原尺寸 + 中心对齐），终帧同步写入用。
        let targetCocoa: CGRect
        let stepPt: CGFloat
        /// 用户重新按下鼠标时返回 true → 立即中止让位（尊重手动拖动）。
        let abortIf: () -> Bool
        let onFinish: (CGRect) -> Void
        let linkTarget = DisplayLinkTarget()
        var link: CADisplayLink?
        var lastWriteAt: CFTimeInterval = 0

        init(window: AXUIElement, writer: AXUIElement, from frame: CGRect,
             to center: CGPoint, stepPt: CGFloat,
             abortIf: @escaping () -> Bool, onFinish: @escaping (CGRect) -> Void) {
            self.window = window
            self.writer = writer
            self.currentAX = flipY(frame).origin
            // 目标帧保持原尺寸，仅把中心移到锚点（与 #01-1 瞬移版 moveToCenter 同一算法）。
            let target = CGRect(x: center.x - frame.width / 2,
                                y: center.y - frame.height / 2,
                                width: frame.width, height: frame.height)
            self.targetCocoa = target
            self.toOriginAX = flipY(target).origin
            self.stepPt = stepPt
            self.abortIf = abortIf
            self.onFinish = onFinish
        }

        func stop() {
            link?.invalidate()
            link = nil
            linkTarget.onTick = nil
        }
    }

    /// 当前 #01-1 离散居中 chaser。与 `activeChaser`（#01-2）互不干扰。
    private static var activePositionChaser: PositionChaser?

    /// #01-1 专用：触发一次离散居中——瞬间设定目标位置，chaser 按 stepPt/帧把窗口对齐过去。
    /// - 只写位置、保持尺寸；不在本函数阻塞、不读屏幕（chaser 内渐进推进）。
    /// - `abortIf` 返回 true（用户按下鼠标）时立即让位，不写终帧、不回调。
    /// - 完成回调 `onFinish` 给目标帧，供 #01-1 同步轮询状态（避免中间帧污染判定）。
    static func smoothCenter(_ window: AXUIElement, frame: CGRect, to center: CGPoint,
                             stepPt: CGFloat, abortIf: @escaping () -> Bool,
                             onFinish: @escaping (CGRect) -> Void) {
        stopCentering()
        guard stepPt > 0, let screen = NSScreen.main ?? NSScreen.screens.first else {
            let target = CGRect(x: center.x - frame.width / 2,
                                y: center.y - frame.height / 2,
                                width: frame.width, height: frame.height)
            setPosition(window, target)
            onFinish(target)
            return
        }
        let chaser = PositionChaser(window: window, writer: makeLowTimeoutWriter(window),
                                    from: frame, to: center, stepPt: stepPt,
                                    abortIf: abortIf, onFinish: onFinish)
        Diag.log("adaptiveCenter chaser START: delta=(\(String(format: "%.1f", chaser.toOriginAX.x - chaser.currentAX.x)), \(String(format: "%.1f", chaser.toOriginAX.y - chaser.currentAX.y))) step=\(stepPt)")
        chaser.linkTarget.onTick = { [weak chaser] link in
            guard let chaser else { return }
            WindowManager.stepCentering(chaser, link)
        }
        let link = screen.displayLink(target: chaser.linkTarget,
                                      selector: #selector(DisplayLinkTarget.tick(_:)))
        chaser.link = link
        activePositionChaser = chaser
        link.add(to: .main, forMode: .common)
    }

    /// #01-1 的 chaser 是否正在移动这扇窗口（poll 据此整轮让路，避免中间帧污染布局判定）。
    static func isCentering(_ window: AXUIElement) -> Bool {
        guard let chaser = activePositionChaser else { return false }
        return CFEqual(chaser.window, window)
    }

    /// 立即停止 #01-1 的 chaser（关闭 #01-1 / 用户重新拖动 / 中途 re-trigger 时调用）。
    static func stopCentering() {
        activePositionChaser?.stop()
        activePositionChaser = nil
    }

    /// #01-1 chaser 的单帧：先判 abort（用户接管则让位）→ 按 stepPt 推进位置 → 去重写 →
    /// 追上则终帧同步写并回调。写频上限 60Hz、20ms 低超时写元素，机制同 #01-2。
    private static func stepCentering(_ chaser: PositionChaser, _ link: CADisplayLink) {
        if chaser.abortIf() {
            Diag.log("adaptiveCenter chaser ABORT (pointer held)")
            stopCentering()   // 用户按下鼠标：窗口停在当前位置，交给手动拖动
            return
        }
        guard link.timestamp - chaser.lastWriteAt >= 1.0 / 61.0 else { return }
        chaser.lastWriteAt = link.timestamp

        let xAdv = advance(chaser.currentAX.x, toward: chaser.toOriginAX.x, step: chaser.stepPt)
        let yAdv = advance(chaser.currentAX.y, toward: chaser.toOriginAX.y, step: chaser.stepPt)
        chaser.currentAX = CGPoint(x: xAdv.value, y: yAdv.value)
        writeAXPosition(chaser.writer, chaser.currentAX)

        guard xAdv.reached && yAdv.reached else { return }
        Diag.log("adaptiveCenter chaser finish")
        stopCentering()
        // 终帧用原元素同步写，保证精确落位（写专用元素超时只有 20ms）。
        setPosition(chaser.window, chaser.targetCocoa)
        chaser.onFinish(chaser.targetCocoa)
    }

    /// 只写 AX 位置（调用方保证已是 AX 坐标系）。
    private static func writeAXPosition(_ window: AXUIElement, _ point: CGPoint) {
        var p = point
        guard let posVal = AXValueCreate(.cgPoint, &p) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal as CFTypeRef)
    }

    /// 只写 AX 尺寸（调用方保证已是 AX 坐标系）。
    private static func writeAXSize(_ window: AXUIElement, _ size: CGSize) {
        var s = size
        guard let sizeVal = AXValueCreate(.cgSize, &s) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal as CFTypeRef)
    }

    /// 保持原尺寸，在给定可用区域内居中（窗口比区域大时则左/上对齐，保证不超出边界）。
    private static func centeredFrame(keeping frame: CGRect, in visible: CGRect) -> CGRect {
        var f = frame
        if frame.width <= visible.width {
            f.origin.x = visible.midX - frame.width / 2
        } else {
            f.origin.x = visible.minX
        }
        if frame.height <= visible.height {
            f.origin.y = visible.midY - frame.height / 2
        } else {
            f.origin.y = visible.minY
        }
        return f
    }

    // MARK: - 坐标转换

    /// Cocoa（左下原点）与 Accessibility（左上原点）的 y 翻转；两个方向公式相同。
    private static func flipY(_ rect: CGRect) -> CGRect {
        // 显示器热插拔瞬间 screens 可能为空，越界会崩；退回 Cocoa 高度差值 0（罕见但必须防）。
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.origin.x,
                      y: primaryHeight - (rect.origin.y + rect.height),
                      width: rect.width,
                      height: rect.height)
    }

}
