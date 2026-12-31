import AppKit
import ApplicationServices

/// #01-3 激活对齐：App 激活时，若其焦点窗口的宽度偏离该 App 已记忆的「有效布局帧」宽度，
/// 自动按记忆布局摆正一次（复用 #01-2 的 `applyFrame` / FrameChaser，含平滑动画与记忆更新）。
///
/// 背景（2026-12-05 排查结论）：照片等 App 会把窗口缩回自己存档的旧帧——既发生在重开时
/// （实测：退出帧宽 1710，重开恢复 1686），也发生在运行中的内部时机（日志实录 06:12:47，
/// 复位拉宽后 12 秒自己缩回并重新居中）。该存档不吸收外部 AX 写入，#01-2 复位的结果会被
/// 覆盖，表现为「差一点点」（1686 = 1710 − 24）。
///
/// 边界约定（用户拍板的方案 3，与方案 2「前台校准」的区别是不做常驻抢窗口控制权）：
/// - 只在 `didActivateApplication` 触发一次；App 在前台期间自己回缩不追，等下次激活拉回。
/// - **只拉大、不拉小（2026-12-07）**：焦点窗口比记忆帧窄才拉回，比记忆帧宽绝不缩小。
/// - 用户手动调整过的新布局会被记忆为新的有效布局帧，之后激活不再拉回。
///   「手动」的判定：尺寸变化期间 1.5s 内有指针按下/抬起（拖拽缩放、双击标题栏、绿色按钮），
///   或采样瞬间指针按住。App 自己回缩（无指针参与）不更新记忆。
/// - 没有有效布局帧记忆的 App 也介入：`windowMode(for:)` 默认 .wide，按宽模式目标顶到头
///   （2026-12-08，解决关掉台前调度后切换窗口不顶头）；例外 App（skipReset）、
///   面积阈值内的小窗、竖屏自适应、与屏幕等大的窗口等守卫仍不介入。
final class ReopenRealignment {
    static let shared = ReopenRealignment()
    private init() {}

    private var enabled = false
    private var activationObserver: NSObjectProtocol?
    /// 激活后的延迟检查：AX 焦点窗口在激活瞬间经常还没就绪（#01-2 日志实录 miss），
    /// App 冷启动时尤其如此（`open` → 激活 → 窗口创建间隔可达数秒）。
    private var pendingCheck: DispatchWorkItem?
    /// 重试计数：只对「窗口还没就绪」重试，窗口就绪后无论拉没拉都停。
    private var alignAttempt = 0
    private let alignMaxAttempts = 8
    private let alignRetryDelay: TimeInterval = 0.7
    /// 0.5s 低频观察：识别「用户手动调整」并更新记忆。有 App 记忆帧时才碰 AX。
    /// 只在指针活动后的短会话里运行（单次定时器自续），空闲时不起任何定时器。
    private var watchTimer: Timer?
    private let watchInterval: TimeInterval = 0.5
    /// 指针最后一次活动之后继续观察的时长（秒）：覆盖「松手后宽度稳定 → 连续两轮一致」的判定。
    private let watchHold: TimeInterval = 2.5

    private func ensureWatching() {
        guard enabled, watchTimer == nil else { return }
        let t = Timer(timeInterval: watchInterval, repeats: false) { [weak self] _ in
            guard let self, self.enabled, self.watchTimer != nil else { return }
            self.watchTimer = nil
            self.sample()
            if self.changeInProgress
                || Date().timeIntervalSince(self.lastPointerActivityAt) < self.watchHold {
                self.ensureWatching()
            } else {
                self.resetSample()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }
    /// 最近一次全局指针按下/抬起的时刻（判定尺寸变化是否用户手动）。
    private var lastPointerActivityAt = Date.distantPast
    /// 浮层跳过日志节流，避免预览期间每 0.5s 一条。
    private var lastOverlayLogAt = Date.distantPast
    private var mouseMonitor: Any?
    /// 上一轮采样的焦点窗口（pid + 宽度），用于「连续两轮一致才算稳定」。
    private var lastSample: (pid: pid_t, width: CGFloat)?
    /// 一次尺寸变化进行中；`changeUserDriven` 记录变化期间是否见过指针活动。
    private var changeInProgress = false
    private var changeUserDriven = false

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        let nc = NSWorkspace.shared.notificationCenter
        if on {
            activationObserver = nc.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil, queue: .main) { [weak self] note in
                self?.handleActivation(note)
            }
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                           .rightMouseDown, .rightMouseDragged, .rightMouseUp,
                           .otherMouseDown, .otherMouseDragged, .otherMouseUp]) { [weak self] _ in
                guard let self else { return }
                self.lastPointerActivityAt = Date()
                self.ensureWatching()
            }
            // 0.5s 观察不改常驻轮询：只有指针活动后的短会话才起定时器，空闲零唤醒。
            ensureWatching()
            Diag.log("activateAlign enabled")
        } else {
            if let activationObserver { nc.removeObserver(activationObserver) }
            activationObserver = nil
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = nil
            watchTimer?.invalidate()
            watchTimer = nil
            pendingCheck?.cancel()
            pendingCheck = nil
            lastSample = nil
            changeInProgress = false
            changeUserDriven = false
        }
    }

    // MARK: - 激活时拉回

    private func handleActivation(_ note: Notification) {
        guard enabled else { return }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let hint = app.bundleIdentifier, !hint.isEmpty else { return }
        pendingCheck?.cancel()
        alignAttempt = 0
        scheduleCheck(hint, delay: 0.6)
    }

    private func scheduleCheck(_ hint: String, delay: TimeInterval) {
        let item = DispatchWorkItem { [weak self] in self?.alignIfNeeded(hint) }
        pendingCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// 「窗口还没就绪」时的重试（总窗口期 ≈ 0.6 + 8×0.7 ≈ 6.2s，覆盖冷启动建窗）。
    /// 只重试"没就绪"类失败；窗口就绪后无论拉没拉都停，不做前台期间追拉（方案 3 边界）。
    private func retryCheck(_ hint: String) {
        guard alignAttempt < alignMaxAttempts else { return }
        alignAttempt += 1
        scheduleCheck(hint, delay: alignRetryDelay)
    }

    private func alignIfNeeded(_ hintBundleID: String) {
        // 廉价检查在前，AX 调用最后（未授权绝不碰 AX）。
        guard enabled, AXIsProcessTrusted() else { return }
        guard WindowManager.chaserState() == nil else { return }  // #01-2 动画中不插手
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier, !bundleID.isEmpty,
              bundleID == hintBundleID,
              bundleID != Bundle.main.bundleIdentifier else { return }
        let mode = Preferences.windowMode(for: bundleID)
        // 没有记忆帧的 App 也介入：windowMode(for:) 默认 .wide，照样能算出「顶到头」的
        // 模式目标（2026-12-08）。此前 `guard let effective else return` 会让这类 App
        // 切换时维持台前调度下的窄宽度，关掉台前调度后不顶头。
        let effective = Preferences.effectiveFrame(mode: mode, for: bundleID)

        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else {
            retryCheck(hintBundleID)  // 冷启动建窗中，窗口稍后就绪
            return
        }
        let window = winRef as! AXUIElement
        // 空格预览文件的 Quick Look 面板会成为 Finder 的 AX 焦点窗口，
        // 不属于真实布局，排除它（不重试，避免预览期间反复探测）。
        if WindowManager.isSystemOverlay(window) {
            logOverlaySkip(window)
            return
        }
        guard !WindowManager.isCentering(window) else {  // #01-1 居中动画中，等它收尾
            retryCheck(hintBundleID)
            return
        }
        guard let frame = WindowManager.judgingFrame(window) else {
            retryCheck(hintBundleID)
            return
        }

        // #01-3 自动复位路径：面积规则在这里生效（手动点复位按钮不走这里、不受面积限制）。
        // 三态模式记录统一管理（2026-12-07 起替代旧例外列表的 skipReset）：
        // 有记录 → 记录说了算（忽略态直接跳过；宽 / 窄态豁免面积规则）；
        // 无记录 → 面积规则照旧。指针按住（用户正在操作）不插手。
        if let record = Preferences.appModeRecordIfPresent(for: bundleID) {
            guard record != .ignored else { return }
        } else {
            guard !WindowManager.isIgnoredByArea(frame, for: .reset) else { return }
        }
        guard NSEvent.pressedMouseButtons == 0 else {  // 用户正按着鼠标，稍后再看
            retryCheck(hintBundleID)
            return
        }
        guard let screen = NSScreen.screens.first(where: {
            $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY))
        }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        // 与屏幕等大的窗口（Finder 桌面视图等）不拉回：AX 不可见小浮窗（Steam 拖动
        // 安装器）前台时 AX 焦点窗口会落到桌面窗口，拉它只会把桌面视图拖走。
        if abs(frame.width - screen.frame.width) <= 2,
           abs(frame.height - screen.frame.height) <= 2 { return }
        // 竖屏自适应：统一全宽布局由那条链路接管，这里不介入。
        guard !(Preferences.portraitAdaptive && screen.frame.height > screen.frame.width) else { return }

        let visible = screen.visibleFrame
        // 当前台前调度状态下的模式目标：台前调度关闭 → margin=0 → 宽模式顶到头(x=0)。
        let modeTarget = WindowManager.targetFrame(for: mode, frame: frame, visible: visible,
                                                   screen: screen, margin: Preferences.effectiveMargin,
                                                   bundleID: bundleID)
        // 目标选择（2026-12-08）：记忆帧是「当时台前调度状态」下的绝对宽度，关掉台前调度后
        // 就过时了。当前模式目标比记忆帧更宽（环境变宽松：台前调度关闭 / 换了更大的屏）时
        // 以模式目标为准，窗口应顶到头；没有记忆帧时也直接用模式目标（默认宽模式 = 顶到头）。
        // 只有记忆帧「存在、合理、且不比模式目标窄」时才沿用（治 App 回缩、尊重手动布局）；
        // 脏帧如 (322,-89) 会被 isFrameWithinScreens 挡掉，退回模式目标。
        let target: CGRect
        if let effective,
           modeTarget.width <= effective.width + 2,
           effective.width <= visible.width + 2, effective.height <= visible.height + 2,
           isFrameWithinScreens(effective) {
            target = effective
        } else {
            target = modeTarget
        }
        // 核心门禁（方案 3）：只对「宽度偏离目标」的窗口拉一次；一致则无事可做。
        // 方向限制（2026-12-07）：**只拉大、不拉小**。功能初衷是治「App 重开/内部时机回缩」，
        // 窗口比目标小才拉回；窗口比目标大时绝不缩小——否则对话框尺寸一旦污染了按 App
        // 记忆的帧（日志实录：迅雷新建任务 596×422 污染 com.xunlei.Thunder 记忆），
        // 激活主窗口就会被缩小成对话框尺寸。小窗口（对话框等）另有面积阈值挡住不会被拉大。
        guard frame.width < target.width - 2 else { return }

        Diag.log("activateAlign app=\(bundleID) mode=\(mode.rawValue) frame=\(frame) "
            + "effective=\(effective.map { "\($0)" } ?? "nil") modeTarget=\(modeTarget) "
            + "target=\(target) → 拉回")
        // applyFrame 会在「帧还没落定」时主动放弃（冷启动开窗动画期间探测会误判可拉伸，
        // 把固定宽度的窗口横向拽偏 —— 设置 App 曾经就这样「打开时往左跳一下」）。
        // 这时按「窗口还没就绪」处理，交给重试窗口再看一次。
        if !WindowManager.applyFrame(window, from: frame, to: target, mode: mode, bundleID: bundleID) {
            retryCheck(hintBundleID)
        }
    }

    // MARK: - 用户手动布局的记忆（0.5s 低频采样）

    private func sample() {
        guard enabled, AXIsProcessTrusted() else { return }
        guard WindowManager.chaserState() == nil else { resetSample(); return }
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier, !bundleID.isEmpty,
              bundleID != Bundle.main.bundleIdentifier else { resetSample(); return }
        let mode = Preferences.windowMode(for: bundleID)
        guard let effective = Preferences.effectiveFrame(mode: mode, for: bundleID) else {
            resetSample(); return
        }

        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { resetSample(); return }
        let win = winRef as! AXUIElement
        // 预览面板的宽度会污染 Finder 的用户布局记忆，命中浮层直接重置采样。
        if WindowManager.isSystemOverlay(win) {
            resetSample()
            logOverlaySkip(win)
            return
        }
        guard let frame = WindowManager.judgingFrame(win) else {
            resetSample(); return
        }
        // 桌面窗口守卫：AX 焦点窗口与屏幕等大（Finder 桌面视图）时不采样。
        // AX 不可见的小浮窗（如 Steam 拖动安装器，2026-12-07 实录）前台时，拖动产生的
        // 「宽度变化 + 指针活动」会把桌面窗口误记为该 App 的用户布局，污染后续激活对齐。
        if NSScreen.screens.contains(where: {
            abs(frame.width - $0.frame.width) <= 2 && abs(frame.height - $0.frame.height) <= 2
        }) { resetSample(); return }

        let pid = front.processIdentifier
        let width = frame.width
        let pointerActive = NSEvent.pressedMouseButtons != 0
            || Date().timeIntervalSince(lastPointerActivityAt) < 1.5

        if let last = lastSample, last.pid == pid {
            if abs(width - last.width) > 0.5 {
                // 宽度在变：记录变化进行中；期间有指针活动则归为用户手动。
                changeInProgress = true
                if pointerActive { changeUserDriven = true }
            } else if changeInProgress {
                // 宽度连续两轮一致（稳定）：只有用户手动的变化才更新记忆，
                // App 自己回缩（照片类）不更新，留给下次激活拉回。
                changeInProgress = false
                if changeUserDriven, abs(width - effective.width) > 2,
                   isFrameWithinScreens(frame) {
                    Preferences.setEffectiveFrame(frame, mode: mode, for: bundleID)
                    Diag.log("activateAlign memorize app=\(bundleID) mode=\(mode.rawValue) "
                        + "frame=\(frame)（用户手动调整，更新记忆）")
                } else if changeUserDriven, !isFrameWithinScreens(frame) {
                    Diag.log("activateAlign memorize skip: 帧不完整落在任一屏可见区内(\(frame))，拒绝污染记忆")
                }
                changeUserDriven = false
            }
        } else {
            changeInProgress = false
            changeUserDriven = false
        }
        lastSample = (pid, width)
    }

    private func resetSample() {
        lastSample = nil
        changeInProgress = false
        changeUserDriven = false
    }

    private func logOverlaySkip(_ window: AXUIElement) {
        let now = Date()
        guard now.timeIntervalSince(lastOverlayLogAt) > 5 else { return }
        lastOverlayLogAt = now
        var subroleRef: CFTypeRef?, titleRef: CFTypeRef?
        let subrole = (AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subroleRef) == .success)
            ? (subroleRef as? String ?? "-") : "-"
        let title = (AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success)
            ? (titleRef as? String ?? "-") : "-"
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let app = NSRunningApplication(processIdentifier: pid)
        Diag.log("activateAlign skip overlay app=\(app?.bundleIdentifier ?? "-") "
            + "subrole=\(subrole) title=\(title)")
    }

    /// 帧是否完整落在任一屏的「可见区」内（3pt 容差）。
    /// 记忆帧与拉回目标都必须是真实可呈现的布局：动画中间帧 / 跨屏拖动残帧
    /// （照片 (322,-89,1710,959) 实录，底边跑到屏幕下沿之外）会被这里挡掉，
    /// 既不写进记忆，也不会被照搬成拉回目标——否则切换 App 时窗口就「挪歪」。
    /// 遍历所有屏：副屏里的合法窗口（如 x=2012）照常通过。
    private func isFrameWithinScreens(_ frame: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        let tol: CGFloat = 3
        return NSScreen.screens.contains { screen in
            let v = screen.visibleFrame
            return frame.origin.x >= v.minX - tol
                && frame.origin.y >= v.minY - tol
                && frame.maxX <= v.maxX + tol
                && frame.maxY <= v.maxY + tol
        }
    }
}
