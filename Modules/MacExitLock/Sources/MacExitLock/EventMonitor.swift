import AppKit
import CoreGraphics

/// 全局键盘事件监听器。
/// - `handle` 是 CGEventTap 回调:本实现把 run loop source 加在 `CFRunLoopGetMain()` 上,
///   因此回调在**主运行循环(主线程)**上执行。回调内做同步拦截决策,
///   arming 的启动/取消也经 `OnMain.run` **同步**执行(已在主线程时),保证状态转换与按键严格同序。
/// - 状态机全部在 main thread 上跑,避免 data race
/// - auto-repeat keyDown 通过 `beginArmingIfNeeded` 幂等保护,不会重置计时
///
/// 会话感知:
/// - tap 与 NSWindow 都绑定在「创建它的登录会话」上,不会随「快速用户切换」跟随。
///   会话切出后必须**彻底拆除** tap(不是简单 tapEnable(false)),否则会出现
///   「按键被吞 + 进度条不弹」的黑洞现象。
/// - 本类持有 `sessionIsActive` 标志。会话非活动期间,`start()` / `restart()` / `handle()`
///   的所有重建/启用路径都会被该标志拦截,确保没有任何路径能复活跨会话的 tap。
///
/// 「必须持续长按」硬约束(本版加固):
/// - 计时锚点 `armStartTime` 在 tap 回调内**同步**记录为「按下那一刻」,不再依赖延后的计时 tick。
/// - `sawQKeyUpSinceArm` 在 tap 回调内**同步**置位:本次按下之后一旦出现 Q 松手,
///   本轮 arming 从此**永不**允许触发退出。
/// - 触发前由 `confirmQuit()` 做闸门校验(未见过松手 + 计时达标)。
///   因此"连续快速点击 ⌘Q"(每次都不足 holdDuration)在结构上不可能触发退出。
final class EventMonitor {
    /// Q 键的物理 keyCode(US QWERTY 布局下恒为 12,与字符无关)
    private static let qKeyCode: Int64 = 12

    /// 受系统保护的 App:即使前台也**永不**经退出锁退出(双重限制,2026-12-07)。
    /// - keyDown 阶段:前台命中 → ⌘Q 不吞不拦直接放行(行为与无退出锁一致,不弹进度条);
    /// - confirmQuit 阶段:兜底闸门,即使因竞态已走到退出,也拒绝 terminate。
    /// 访达默认没有退出菜单项,退出会带走桌面状态;只防误触,不防真正的退出意图
    /// (用户仍可用 AppleScript / 活动监视器退出访达)。
    private static let protectedBundleIDs: Set<String> = ["com.apple.finder"]

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let settings: Settings
    private weak var bezel: BezelWindowController?

    /// tap 是否在跑。供 AppDelegate.applicationDidBecomeActive 重试使用。
    var isRunning: Bool { tap != nil }

    /// tap 启动状态变化回调(AppDelegate 据此刷新菜单栏图标与提示项)。
    /// 参数 true 表示成功创建/重启;false 表示权限不足导致创建失败。
    var onRunningStateChanged: ((Bool) -> Void)?

    // MARK: - 会话标志(tap 线程也要读,故用锁保护)

    private let sessionLock = NSLock()
    private var sessionActiveStorage = true

    /// 当前登录会话是否活动。
    /// - `true`:正常;tap 可运行。
    /// - `false`:当前会话已切出(快速用户切换);tap 必须已拆除,且不得再被任何路径重建。
    /// 该属性可能被 CGEventTap 回调读取(handle 中做放行判断),因此加锁保护。
    var sessionIsActive: Bool {
        get { sessionLock.lock(); defer { sessionLock.unlock() }; return sessionActiveStorage }
        set { sessionLock.lock(); sessionActiveStorage = newValue; sessionLock.unlock() }
    }

    // MARK: - 按键/长按状态(全部在 main thread 上访问:handle 回调亦运行于主线程)

    private var isArming = false
    /// Q(带 Cmd)当前是否处于「按下」状态。用于区分"首次按下"与"长按 auto-repeat",
    /// 保证必须松手再按才会重新触发,避免按住期间进度条反复弹起。
    private var qCmdDown = false
    /// 本次按下的时刻(在 tap 回调内**同步**记录),作为计时唯一锚点。
    private var armStartTime: TimeInterval = 0
    /// 本次按下之后是否见过 Q 的松手。一旦为 true,本轮 arming **绝不**允许触发退出。
    private var sawQKeyUpSinceArm = false
    private var armingApp: NSRunningApplication?
    private var timer: DispatchSourceTimer?
    /// arming 安全超时计时器:若超过 holdDuration + 缓冲仍未结束(极端情况下 keyUp 漏接 / 主循环卡死),
    /// 强制取消,防止误退出或 arming 卡死。
    private var safetyTimer: DispatchSourceTimer?
    /// arming 轮次计数。每开始/取消一轮都 +1,使上一轮可能仍在队列中、尚未执行的旧 timer
    /// 回调因 epoch 不匹配而直接丢弃,避免往 bezel 写入过期进度。
    private var armingEpoch = 0

    init(settings: Settings, bezel: BezelWindowController) {
        self.settings = settings
        self.bezel = bezel
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        timer?.cancel()
        safetyTimer?.cancel()
    }

    // MARK: - 会话生命周期

    /// 由 AppDelegate 在收到 `NSWorkspace.sessionDidResignActive/BecomeActive` 时调用。
    /// - Parameter active:
    ///   - `false`:置标志(立即,含 handle 可见),彻底取消 arming 并拆除 tap。
    ///     标志先翻转,即便紧接着有并发路径试图重建,也会被 `start()`/`restart()` 拦下。
    ///   - `true`:仅置标志;真正的 tap 重建交由 AppDelegate 调 `syncTapState()` 完成,
    ///     以便统一尊重「总开关 + 排除列表」。
    func setSessionActive(_ active: Bool) {
        sessionIsActive = active
        guard !active else {
            DiagnosticLog.log("会话标志 → 活动(等待 AppDelegate 重建 tap)")
            return
        }
        DiagnosticLog.log("会话标志 → 非活动:取消 arming 并彻底拆除 tap")
        // 拆除必须在 main run loop 上做(其 source 挂在 main run loop)。
        OnMain.run {
            self.cancelArming()
            self.teardownTap(reason: "登录会话失活")
        }
    }

    /// 彻底拆除事件 tap:从 main run loop 移除 source、禁用并释放 CFMachPort、置 nil。
    /// 这是「从零重建」的前置步骤,用于会话切换 / 睡眠唤醒 / 显示器变化 / 看门狗发现的静默失效。
    /// - Note: 必须在 main run loop 所在的线程(main)上调用。
    private func teardownTap(reason: String) {
        guard tap != nil || runLoopSource != nil else { return }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        DiagnosticLog.log("事件 tap 已彻底拆除(\(reason))")
    }

    /// 启动 event tap。返回 true 表示 tap 创建成功(权限到位)。
    @discardableResult
    func start() -> Bool {
        // 会话非活动:绝不创建/启用 tap。这是「会话切出后不得重建 tap」的第一道闸门。
        guard sessionIsActive else {
            DiagnosticLog.log("start() 被忽略:当前登录会话非活动,不创建 tap")
            return false
        }

        // 幂等:已存在 tap 则确保启用,不重复创建(避免泄漏旧 tap 与重复回调)
        if let existing = tap {
            CGEvent.tapEnable(tap: existing, enable: true)
            DiagnosticLog.log("事件 tap 已存在,确保启用")
            onRunningStateChanged?(true)
            return true
        }

        let eventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()

        let callback: CGEventTapCallBack = { _, type, event, refcon -> Unmanaged<CGEvent>? in
            guard let refcon = refcon else { return Unmanaged.passRetained(event) }
            let monitor = Unmanaged<EventMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type: type, event: event)
        }

        // 层级与类型不许改:
        // - `.cghidEventTap`:必须保持 HID 层级(Session 级 tap 自 macOS 15 起受焦点过滤,
        //   只在自身进程有焦点时才收事件,会导致拦截失效)。
        // - `.defaultTap`:必须保持主动型(可修改/拦截事件流);`.listenOnly` 会被安全输入模式停用。
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(eventMask),
            callback: callback,
            userInfo: refcon
        ) else {
            DiagnosticLog.log("❌ 无法创建 event tap —— 请到「系统设置 → 隐私与安全性 → 辅助功能」授予权限后重启本工具")
            onRunningStateChanged?(false)
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        runLoopSource = source
        DiagnosticLog.log("✅ event tap 已创建并启用(.cghidEventTap / 主动型)")
        onRunningStateChanged?(true)
        return true
    }

    /// 完全停止事件监听:禁用并释放 tap、拆除 run loop source、清掉 arming。
    /// 用于"排除列表"中的 App 前台时 —— 彻底移除主动型 tap,
    /// 让键盘行为回退到"本工具不存在"的状态,从而不影响其键盘虚拟化(Q 键正常)。
    /// - Note: 用 `OnMain.run` 包裹,保证在 main run loop 所在线程执行。
    ///   `OnMain.run` 在已处于主线程时是**同步**执行,因此调用方紧随其后的 `isRunning` 判断仍然有效。
    func stop() {
        OnMain.run {
            self.cancelArming()
            self.teardownTap(reason: "主动停止(总开关关闭 / 排除列表暂停)")
            // 通知 UI:监听已停止(配合 pausedForExclusion 区分"暂停"与"未授权")
            self.onRunningStateChanged?(false)
        }
    }

    /// tap 是否仍处于启用状态(看门狗用于判断 tap 是否被系统静默停用)。
    func isEventTapEnabled() -> Bool {
        guard let tap = tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    /// 重启事件监听(看门狗 / 唤醒 / 显示器变化时调用):
    /// **彻底拆除后从零重建**,而不是简单 `tapEnable(true)`。
    /// 系统会在睡眠唤醒、会话锁定/切换、显示器变化时静默杀死 tap,只有重建才可靠恢复。
    /// - Note: 用 `OnMain.run` 包裹,保证在 main run loop 所在线程执行。
    ///   `OnMain.run` 在已处于主线程时是**同步**执行,因此调用方紧随其后的 `isRunning` 判断仍然有效。
    func restart() {
        OnMain.run {
            guard self.sessionIsActive else {
                DiagnosticLog.log("restart() 被忽略:当前登录会话非活动")
                return
            }
            DiagnosticLog.log("重建事件 tap(彻底拆除后从零创建)")
            self.cancelArming()                 // 重建期间不应残留半途的 arming 状态
            self.teardownTap(reason: "重建前置拆除")
            _ = self.start()
        }
    }

    // MARK: - 事件分发(主运行循环:同步决策)

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS 可能因超时/用户输入临时禁用 tap,要主动重启
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let kind = (type == .tapDisabledByTimeout) ? "超时" : "用户输入"
            DiagnosticLog.log("⚠️ tap 被系统停用(\(kind))")
            // 会话非活动:不重新启用(否则会复活跨会话 tap),直接放行。
            guard sessionIsActive else {
                DiagnosticLog.log("会话非活动:不重新启用 tap,放行事件")
                return Unmanaged.passRetained(event)
            }
            if let tap = self.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passRetained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        let cmdDown = flags.contains(.maskCommand)
        let isQKey = (keyCode == Self.qKeyCode)

        // 诊断:Q 事件按「是否带 ⌘」如实标注,避免把普通打字的 Q 松手误标成「⌘Q keyUp」。
        // 为控制日志体积,仅记录与 ⌘Q 组合相关的事件(纯 Q 打字不记)。
        if isQKey {
            if type == .keyDown {
                if cmdDown { logQEvent(kind: "⌘Q keyDown") }
            } else if type == .keyUp {
                if cmdDown || qCmdDown {
                    logQEvent(kind: cmdDown ? "⌘Q keyUp" : "Q keyUp(⌘已先松开→取消本轮)")
                }
            }
        }

        // 会话非活动(即使拆除因故未生效、tap 仍活着):绝不吞键,直接放行。
        // 这是避免「按键被吞 + 进度条不弹」黑洞的兜底闸门。
        guard sessionIsActive else {
            return Unmanaged.passRetained(event)
        }

        guard settings.enabled else {
            return Unmanaged.passRetained(event)
        }

        switch type {
        case .keyDown:
            if cmdDown && isQKey {
                // 仅拦截"纯 ⌘Q":不含 Shift / Option / Control。
                // 否则 ⌘⇧Q、⌘⌥Q 等组合会被误吞(部分 App 用 ⌘⇧Q 作"退出并保留窗口"等)。
                let otherMods = flags.contains(.maskShift)
                    || flags.contains(.maskAlternate)
                    || flags.contains(.maskControl)
                if !otherMods {
                    // 受保护 App(访达等)前台:⌘Q 不吞不拦,放行给系统按默认行为处理
                    // (访达对 ⌘Q 本来就无动作),不启动 arming、不弹进度条。
                    let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    if let frontBundle, Self.protectedBundleIDs.contains(frontBundle) {
                        if qCmdDown {
                            qCmdDown = false
                            OnMain.run { [weak self] in self?.cancelArming() }
                        }
                        DiagnosticLog.log("⌘Q keyDown → 前台是受保护 App(\(frontBundle)),放行不拦截")
                        return Unmanaged.passRetained(event)
                    }
                    // 只在「Q 从抬起变为按下」这一次触发;长按产生的 auto-repeat keyDown 直接忽略,
                    // 否则按住期间(尤其进度走完、目标 App 退出后)重复 keyDown 会反复重新弹起进度条。
                    // 必须松手(keyUp)再按,才会重新触发。
                    if !qCmdDown {
                        qCmdDown = true
                        // 计时锚点与"本轮尚未松手"标志在回调内**同步**记录 —— 这是硬约束的根基:
                        // 计时从"按下那一刻"起算,且任何后续松手都会永久否决本轮。
                        armStartTime = Date().timeIntervalSince1970
                        sawQKeyUpSinceArm = false
                        DiagnosticLog.log("⌘Q keyDown → 拦截,启动 arming(锚点=\(Self.fmt(armStartTime)))")
                        OnMain.run { [weak self] in self?.beginArmingIfNeeded() }
                    }
                    return nil
                }
                // 含其他修饰键的 ⌘Q 组合:不拦截,放行给 App 自身处理
                if qCmdDown {
                    qCmdDown = false
                    OnMain.run { [weak self] in self?.cancelArming() }
                }
                return Unmanaged.passRetained(event)
            }
            // 其他键(或 Q 但没带 Cmd)→ 打断当前组合,取消并复位
            if qCmdDown {
                qCmdDown = false
                OnMain.run { [weak self] in self?.cancelArming() }
            }
            return Unmanaged.passRetained(event)

        case .keyUp:
            if isQKey {
                // 同步置位:本轮一旦出现 Q 松手,此后**绝不允许**触发退出。
                sawQKeyUpSinceArm = true
                qCmdDown = false
                DiagnosticLog.log("Q keyUp(带⌘=\(cmdDown)) → 本轮永久取消(绝不再触发)")
                OnMain.run { [weak self] in self?.cancelArming() }
                // 注意:只拦截 ⌘Q 的 keyDown,不要吞 Q 的 keyUp。
                // 否则 ABC 英语输入法收不到 keyUp 会按键状态失步,导致单独按 Q 失灵;
                // 输入法(拼音等)走自己的 TSM 状态机不受影响,正好暴露此 bug。
                return Unmanaged.passRetained(event)
            }
            return Unmanaged.passRetained(event)

        case .flagsChanged:
            if !cmdDown {
                // Cmd 松开 → 组合失效,必须重新按下 ⌘+Q 才再触发
                if qCmdDown {
                    qCmdDown = false
                    sawQKeyUpSinceArm = true     // ⌘ 先松开同样视为本轮结束,绝不触发
                    OnMain.run { [weak self] in self?.cancelArming() }
                }
            }
            return Unmanaged.passRetained(event)

        default:
            return Unmanaged.passRetained(event)
        }
    }

    /// 记录一次与 ⌘Q 组合相关的按键事件:会话是否活动 + 前台 App 的 bundleID。
    private func logQEvent(kind: String) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "(未知)"
        DiagnosticLog.log("收到 \(kind) | 会话活动=\(sessionIsActive) | 前台App=\(front)")
    }

    // MARK: - 状态机(全部在 main thread)

    /// 启动或忽略(幂等)。auto-repeat keyDown 命中此分支后直接 return,不会重置计时。
    private func beginArmingIfNeeded() {
        // 会话非活动:不弹 bezel(bezel 窗口属于旧会话,无法在当前会话渲染)。
        guard sessionIsActive else {
            DiagnosticLog.log("beginArmingIfNeeded 被忽略:会话非活动")
            return
        }
        // 本轮的锚点/松手标志已由 handle() 在按下瞬间同步写入;此处只做安全守卫:
        // 若此刻已见过松手(理论上不该发生),不得开始计时。
        guard !sawQKeyUpSinceArm else {
            DiagnosticLog.log("beginArmingIfNeeded 被忽略:本轮已见过松手")
            return
        }
        if isArming {
            // 防御:上一轮未按预期取消(极端情况下 keyUp 漏接 / 主循环卡顿)时,先彻底复位。
            cancelArming()
            qCmdDown = true   // 本轮正在按住,Q 状态不能被上一轮的复位清掉
        }
        isArming = true
        armingApp = NSWorkspace.shared.frontmostApplication
        armingEpoch += 1                                  // 新的一轮:作废上一轮可能仍在队列里的旧 timer 回调
        let myEpoch = armingEpoch
        bezel?.show()
        bezel?.updateProgress(0)                          // 立刻归零,确保无论首帧何时渲染都从 0 开始
        let elapsedSoFar = Date().timeIntervalSince1970 - armStartTime
        DiagnosticLog.log("arming 开始(目标 App=\(armingApp?.bundleIdentifier ?? "(未知)"),时长=\(settings.holdDuration)s,按下已过=\(Self.fmt(elapsedSoFar))s)")
        startTimer(epoch: myEpoch)
        scheduleSafetyTimer(epoch: myEpoch)
    }

    private func cancelArming() {
        guard isArming else { return }
        isArming = false
        qCmdDown = false                                // 复位按键状态,避免成功退出后 qCmdDown 残留为 true 导致下次 ⌘Q 被静默吞掉
        armingEpoch += 1                                 // 作废当前 timer 可能已在队列中、尚未执行的旧回调
        timer?.cancel()
        timer = nil
        safetyTimer?.cancel()
        safetyTimer = nil
        armingApp = nil
        bezel?.hide()
        DiagnosticLog.log("arming 取消")
    }

    /// arming 安全超时:在 holdDuration + 缓冲后若仍处 arming(未正常完成也未收到松开),强制取消。
    /// 兜底极端情况(keyUp 漏接 / 主运行循环长时间卡顿),避免误退出或 arming 卡死。
    private func scheduleSafetyTimer(epoch: Int) {
        safetyTimer?.cancel()
        let buffer: TimeInterval = 1.0
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + settings.holdDuration + buffer)
        t.setEventHandler { [weak self] in
            guard let self = self, self.isArming, self.armingEpoch == epoch else { return }
            DiagnosticLog.log("⚠️ 安全超时:arming 未在预期时间内结束,强制取消")
            self.cancelArming()
        }
        t.resume()
        safetyTimer = t
    }

    private func startTimer(epoch: Int) {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(16))
        // 计时锚点为「按下那一刻」(armStartTime,在 tap 回调内同步记录),不再使用"首个 tick 记基准"。
        // 这样进度严格对应"从按下到现在的持续时长",不受 UI 延迟/tick 抖动影响。
        t.setEventHandler { [weak self] in
            // 三重守卫:epoch 不匹配 = 上一轮残留 timer;isArming=false = 已取消;
            // sawQKeyUpSinceArm=true = 本轮已发生松手 → 一律丢弃,绝不推进进度、绝不触发。
            guard let self = self,
                  self.isArming,
                  self.armingEpoch == epoch,
                  !self.sawQKeyUpSinceArm else { return }
            let elapsed = Date().timeIntervalSince1970 - self.armStartTime
            let progress = min(1.0, elapsed / self.settings.holdDuration)
            self.bezel?.updateProgress(progress)
            if progress >= 1.0 {
                self.confirmQuit()
            }
        }
        t.resume()
        timer = t
    }

    private func confirmQuit() {
        // 触发前闸门:必须「本轮从未出现松手」且「持续时长已达 holdDuration」。
        // 任一不满足即放弃退出并取消本轮 —— 这是"必须持续长按"的最后一道硬约束,
        // 使"连续快速点击 ⌘Q"(每次不足 holdDuration)在结构上不可能触发退出。
        let elapsed = Date().timeIntervalSince1970 - armStartTime
        // 以下键态仅用于诊断留痕,不参与判定。原因(本机实测):
        // 本工具用 head-insert HID tap 主动吞掉 ⌘Q 的 keyDown(return nil),
        // 实测表明被吞掉的按键不会更新 CGEventSource 键态表(合成事件下
        // hidSystemState / combinedSessionState 均为 false),若将其作为闸门,
        // 正常长按也将永远无法退出 —— 故降级为"只记录、不判定"。
        let qHid = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(Self.qKeyCode))
        let qComb = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(Self.qKeyCode))
        let cmdComb = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)

        guard !sawQKeyUpSinceArm, elapsed >= settings.holdDuration else {
            DiagnosticLog.log("触发被拒:见过松手=\(sawQKeyUpSinceArm) elapsed=\(Self.fmt(elapsed))s holdDuration=\(settings.holdDuration)s | 键态诊断(不判定) Q(hid)=\(qHid) Q(comb)=\(qComb) ⌘(comb)=\(cmdComb) → 取消本轮")
            cancelArming()
            return
        }
        // 先取出目标 App,再 cancelArming(它会把 armingApp 置 nil),
        // 否则 terminate 永远打不到目标 —— 表现为"进度条走完但 App 不退出"。
        let target = armingApp
        // 兜底闸门:受保护 App(访达等)永不允许经退出锁退出(即使因竞态已走到这里)。
        if let bundleID = target?.bundleIdentifier, Self.protectedBundleIDs.contains(bundleID) {
            DiagnosticLog.log("⚠️ 目标 \(bundleID) 是受保护 App,拒绝退出,仅取消本轮")
            cancelArming()
            return
        }
        cancelArming()
        DiagnosticLog.log("触发通过:elapsed=\(Self.fmt(elapsed))s holdDuration=\(settings.holdDuration)s 目标App=\(target?.bundleIdentifier ?? "(未知)") | 键态诊断(不判定) Q(hid)=\(qHid) Q(comb)=\(qComb) ⌘(comb)=\(cmdComb)")
        // 让被保护的 App 真正退出 —— 我们只防误触,不阻止真正的退出意图
        target?.terminate()
        // Mac退出锁 自身继续运行,用户可从菜单栏主动退出
    }

    /// `Date.timeIntervalSince1970` 的毫秒级可读格式。
    private static func fmt(_ t: TimeInterval) -> String {
        String(format: "%.3f", t)
    }
}

/// 在 main 线程执行闭包:已在 main 则**同步**执行,否则异步派发到 main。
/// 用于把 CGEventTap 回调(已在主线程)内的状态收尾动作搬到主运行循环并保持时序;
/// 注意其"已在主线程即同步"的语义 —— 调用方可以在其后立即读取最新状态。
enum OnMain {
    static func run(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
