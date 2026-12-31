import Cocoa
import CoreGraphics
import ApplicationServices
import CoreFoundation
import Dispatch

/// 「自适应居中」常驻服务：模拟 iPad 多任务式的窗口自动居中。
///
/// 开关打开时：
/// 1. **首次**激活某个窗口 → 居中到所在屏幕可见区中心。每个窗口维护一份记录：
///    用户之后手动把窗口挪离中心（固定在某一侧），就不再因「激活」而居中；
///    拖回中心或触发磁吸吸附后恢复。窗口销毁后重新打开视为新的首次。
/// 2. 窗口中心所在屏幕变化 → **等光标松开后**才居中到新屏幕可见区中心。
///    拖动过程中一律不写 AXPosition，避免光标还按着时窗口被拽向新屏幕中心产生漂移。
/// 3. **拖动窗口四条边拉伸时「对边联动」**（等价于按住 Option 拉伸）：锁定的锚点分两种 ——
///    居中窗口锁屏幕可见区中心（行为与旧版完全一致）；**不在中心的窗口锁「拖拽前的窗口自身
///    中心」**。后者是关键：被复位功能（#01-2）忽略的 App 不会回到屏幕正中心，窗口长年停在
///    偏侧位置，旧版用「上一轮是否位于屏幕正中心」当门禁，这类窗口拖边时会退化成普通拉伸
///    （只有被拖的那条边动）。改为「锁窗口自身中心」后，窗口停在哪里拖边都能对边联动。
///    只对**用户按住鼠标拖边**生效；系统双击边缘顶到头、App 自己改尺寸这类自动拉伸仍只在
///    窗口居中时补偿，避免把系统 / App 的布局意图改掉。
///    **水平（左右）每轮补偿，垂直（上下）每 6 轮补偿一次**（6 × 100ms ≈ 600ms）；
///    窗口某一端已顶到可见区上 / 下边缘时不写垂直位置。
///    这层降频只作用于「用户按住鼠标拉伸」；系统自己的边缘动画见第 9 项，整段禁止写入。
/// 4. 拖动窗口**穿越**中心磁吸范围的边界 —— **进入或离开都震动一下**
///    （反馈强度在设置里三档可选：轻 / 中 / 强，默认「轻」），让用户知道窗口刚进 / 刚出范围；
///    进入后松开鼠标 → 吸附到中心。判定只看窗口是否跨越边界，与窗口当前是否已居中、
///    是否被锁定、是否被记录为「用户定位」无关。
/// 5. **例外**：系统级临时浮层完全不参与 —— 菜单栏的控制中心 / 通知中心 / 各类菜单、
///    cmd+空格 呼出的系统级搜索（Spotlight / 聚焦）、Siri 面板等，位置一律由系统自管。
///    识别分三层：显式名单 / 系统自带且非 Dock 常驻进程（见 `isExcluded(_:)`）/
///    `AXSystemDialog` 窗口子角色；并在**取窗口之前**先判系统级 AX 焦点应用 ——
///    否则浮层切换瞬间读不到窗口时会绕过排除、清空状态，关掉浮层后把原窗口误判成首次激活居中。
/// 6. **判定「光标是否松开」**：以全局鼠标事件（down / dragged / up）为主，
///    叠加 `NSEvent.pressedMouseButtons` 的硬件左键状态兜底 —— 系统级拖移有时不给到
///    `leftMouseDown`，只看事件状态会误判成「已松手」而在拖动中提前居中。
/// 7. **从不改尺寸，只写位置**：本服务一律只写 `AXPosition`，绝不写 `AXSize`。
///    此前有一项「贴边补齐」：双击窗口边缘后检测单侧贴边 + 松手 + 帧稳定，把另一端也拉到
///    对侧边缘（写 `AXSize`）。它与复位的目标布局重叠，而且"鼠标在窗口边缘附近按下"极易被
///    误记成双击手势 —— 例如点设置面板里靠右的「移除例外 App」按钮，接着刚纳入居中的窗口
///    就被拉到上下 / 左右铺满。已整体移除：窗口铺满、拉伸、尺寸摆正都是复位窗口（#01-2）的职责。
/// 8. **忽略的 App 优先于面积规则**：设置里「忽略的 App」列表中的条目，是否参与自适应居中
///    完全由是否在「自适应居中」例外列表中决定（在列表 = 不参与），**不再叠加面积规则** ——
///    否则「不在列表 = 照常居中」会被按尺寸的一刀切悄悄覆盖（默认 iPhone 镜像就属于这种情况）。
///    未列入列表的 App 才走面积规则：面积不超过「忽略自适应居中的窗口面积」阈值（默认 240000，
///    约 326×719 = 234394）的窗口，连同调度中心缩略窗口、系统小浮层、最小化窗口等一律透明跳过
///    （不居中、不补偿、不磁吸、不震动、不写位置），且**保持轮询状态** ——
///    退出调度中心回到原窗口时不会被误判为「首次激活」而居中。
///    判定统一走 `WindowManager.isIgnoredByArea(_:for:)`，按功能取各自的阈值：
///    自适应居中用「忽略自适应居中的窗口面积」，自动复位（#01-3）用「忽略复位的窗口面积」；
///    手动点复位按钮（#01-2）不看面积阈值，显式点击一律尝试复位（2026-12-11）；0 = 不启用。
/// 9. **系统边缘动画会话内一律不写窗口几何**：双击上 / 下边缘（改高度）或左 / 右边缘
///    （改宽度）后由系统自己跑的「把一端顶到边」动画，特征是「光标已松开 + 尺寸逐轮变化」。
///    这段会话内**整个轮询不写 AXPosition / AXSize**，而不是只跳过某个分支的 y ——
///    磁吸吸附、贴边补齐、激活/跨屏居中都会写完整两轴位置，任意一个都能把动画拽住；
///    横向动画还会被分支 3 每轮一次的水平居中补偿（写 x）反复拉回中心，表现为拉伸卡顿。
///    会话用「最近一次变化时刻 + 安静期」延续，覆盖动画缓动接近终点时尺寸差 <1pt 的帧；
///    用户按住鼠标拉伸时 `isPointerHeld` 为真，不进门禁，中心锁定照常工作。
///    会话结束后帧稳定若干轮，再由第 7 项补齐另一端。
/// 10. **首次激活只平移居中，不改尺寸**：优先级是「先居中，后自动对齐宽度」。
///     窗口刚出现时系统常把它摆到一侧（如「快捷指令」记住了靠右的位置），此时只做平移
///     居中；宽度对齐交给用户显式复位（#01-2），绝不因「窗口刚出现」自动拉伸到目标宽度。
///     台前调度挤偏留下的左右缝隙同样由用户复位处理。
///
/// 技术边界：Accessibility API 不能拦截系统拖动 / 拉伸，只能观察结果后补偿，
/// 所以「拖边对边联动」是事后把位置写回去，会有一个轮询间隔内的短暂位移。
/// 本服务永远只写 `AXPosition`，任何情况下都不写 `AXSize`。
final class AdaptiveCenterManager {
    static let shared = AdaptiveCenterManager()

    /// 轮询间隔（秒）：检测窗口切换、跨屏、尺寸变化。
    private let pollInterval: TimeInterval = 0.1
    /// 空闲心跳（秒）：没有用户交互、没有待办动作时降到 1Hz。
    /// 状态机的快节奏判定（拖边补偿、松手吸附、边缘动画门禁）只在鼠标交互期间有意义，
    /// 交互期间由鼠标事件 / 激活通知把轮询拉回 `pollInterval`，语义与常驻 100ms 完全一致。
    private let idlePollInterval: TimeInterval = 1.0
    /// 最近一次鼠标事件 / 激活事件之后保持快轮询的时长（秒）：
    /// 覆盖松手后的 releaseGrace、拖拽会话超时判定与边缘动画安静期（0.35s）。
    private let fastPollHold: TimeInterval = 2.0
    /// 磁吸半径由设置里的「吸附率」决定（见 `Preferences.snapRatio`），
    /// 按屏幕可见区宽 / 高的百分比实时读取，默认 8%。
    /// 判定「已居中」的容差（逻辑分辨率 / 点）。
    private let centerTolerance: CGFloat = 2
    /// 判定「用户手动移动过窗口」的位移阈值：小于它的抖动（如 AX 写入误差）不算。
    private let manualMoveTolerance: CGFloat = 12
    /// 垂直（上下）补偿相对水平（左右）的降频倍数：6 ⇒ 每 6 轮（6 × 100ms ≈ 600ms）才写一次 y。
    /// 这只作用于按住鼠标手动拉伸窗口的场景，
    /// 系统自己的边缘动画由下面的「边缘动画安静期」整段禁止写入。
    private let verticalCompensationDivisor = 6
    /// 「系统边缘动画会话」的安静期（秒）：最近一次「松手且窗口尺寸在变」之后的这段时间内，
    /// 整轮不写任何窗口几何。0.35s 覆盖动画缓动收尾（尺寸差 <1pt 的帧不再误判为动画结束），
    /// 也给贴边补齐留出稳定的帧。仅影响系统动画，不影响用户按住鼠标的拉伸。
    /// 双击上 / 下边缘（改高度）与左 / 右边缘（改宽度）都会触发这段系统动画，
    /// 所以高度或宽度任一在变都算会话进行中：只在纵向做门禁时，横向动画仍会被
    /// 每轮一次的水平居中补偿（写 x）拽住，表现成「拉伸卡顿 / 只拉一半」。
    private let edgeAnimationQuietPeriod: TimeInterval = 0.35
    /// 判定窗口上 / 下端已顶到屏幕可见区边缘的容差（pt）。
    private let verticalEdgeTolerance: CGFloat = 2
    /// 连续多少轮读不到焦点窗口才真正清空状态（5 × 100ms = 500ms）。
    /// 浮层弹出 / 应用切换瞬间 `kAXFocusedApplicationAttribute` 会短暂返回 `cannotComplete`，
    /// 立刻清空状态会让焦点恢复后把原窗口误判成「窗口切换」而重新居中；
    /// 窗口真的关闭（持续读不到）仍按原语义清空。
    private let emptyFocusGrace = 5
    /// 松手事件丢失时的兜底（秒）：超过这么久没有任何拖拽事件就结束拖拽会话。
    /// 是否真的松手仍由 `isPointerHeld` 的硬件按键状态判定，按住不动不会被误判。
    private let dragSessionTimeout: TimeInterval = 5.0
    /// 松手后的稳定宽限（秒）：等系统把跨屏 / 边缘吸附动画的最终位置写完再居中，
    /// 避免用拖动结束瞬间的中间帧算位置。
    private let releaseGrace: TimeInterval = 0.1

    // MARK: - 磁吸震动（三档可选）
    /// 反馈模式与脉冲数由设置里的「震动强度」决定（见 `Preferences.hapticStrength` /
    /// `HapticStrength`）：轻 = `.alignment` × 1，中 = `.generic` × 2，
    /// 强 = `.levelChange` × 2。默认「轻」。
    ///
    /// Apple 的 `perform(_:performanceTime:)` **没有强度参数**，只有 `generic` / `alignment` /
    /// `levelChange` 三种 `FeedbackPattern`，力度由系统按设备与用户偏好决定；这里用
    /// 「模式 + 脉冲数」组合成三档可感知强弱。`.alignment` 是 Apple 刻意最轻的对齐反馈，
    /// `.levelChange` 是更 firm 的离散档位 detent。不连发 3 次以上（Apple 警告过度反馈
    /// 会被当成故障、促使用户彻底关闭触觉反馈）。
    /// 两次「边界穿越」反馈之间的最短间隔（秒）。窗口正好压在磁吸边界上手抖时，
    /// 会连续进 / 出范围；不加冷却会连震成一片（Apple 也警告过度反馈会被当成故障）。
    /// 0.15s 足够滤掉抖动，又不影响正常拖过边界再拖回来的两次独立反馈。
    private let hapticBoundaryCooldown: TimeInterval = 0.15

    /// 不参与自适应居中的「系统级临时浮层」显式名单。
    ///
    /// 这类窗口（菜单栏控制中心、通知中心、菜单栏下拉菜单、系统搜索、Siri 等）都是点开才创建、
    /// 关掉就消失的面板，位置由系统按菜单栏图标 / 屏幕边缘自管；强行居中会把它拖到可见区正中，
    /// 既挡住原内容又很突兀。名单里的条目依据 `NSRunningApplication` 的进程归属确定；
    /// 名单之外还有一条通用规则（见 `isExcluded(_:)`），不必逐个枚举每个系统后台进程。
    private static let excludedBundleIDs: Set<String> = [
        "com.apple.Spotlight",                          // cmd+空格 系统级搜索
        "com.apple.controlcenter",                      // 菜单栏「控制中心」
        "com.apple.controlcenter.helper",
        "com.apple.notificationcenterui",               // 通知中心
        "com.apple.UserNotificationCenter",             // 通知横幅
        "com.apple.SoftwareUpdateNotificationManager",  // 系统更新提示
        "com.apple.systemuiserver",                     // 菜单栏图标菜单
        "com.apple.MenuBarAgent",
        "com.apple.TextInputMenuAgent",                 // 输入法菜单
        "com.apple.WindowManager",                      // 台前调度侧边条
        "com.apple.dock",
        "com.apple.dock.extra",
        "com.apple.loginwindow",
        "com.apple.universalcontrol",                   // 通用控制
        "com.apple.campo",                              // Siri
    ]
    private static let excludedAppNames: Set<String> = [
        "Spotlight", "聚焦", "控制中心", "控制中心帮助程序", "通知中心",
        "Siri", "程序坞", "程序坞附加项", "登录窗口", "通用控制",
        "SystemUIServer", "MenuBarAgent", "TextInputMenuAgent", "WindowManager",
    ]

    private var enabled = false
    private var timer: Timer?
    private var mouseMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    /// 最近一次用户交互（鼠标按键 / 激活 / 屏幕配置变化）的时刻，决定是否保持快轮询。
    private var lastInteractionAt = Date.distantPast

    /// 未授权时的低频探测定时器。只调 `AXIsProcessTrusted()`，**绝不碰任何 AX API**：
    /// macOS 15 对「未授权却访问其他 App 窗口」的反应是弹「设备控制和数据访问」对话框，
    /// 若仍按正常轮询频率访问，就会变成点完「拒绝」下一轮又弹，无限循环。
    private var permissionTimer: Timer?
    /// 上次主动弹系统授权框的时间，用于防连点重复弹。
    private var lastPermissionPromptAt = Date.distantPast

    /// 上一轮轮询的状态。
    private var lastWindow: AXUIElement?
    private var lastFrame: CGRect?
    private var lastScreenID: String = ""
    private var wasCentered = false

    /// 每个窗口一份记录：区分「首次 / 用户已手动定位」，避免把用户固定在一侧的窗口又居中。
    /// 记录只在内存中维护，窗口销毁后由 `pruneDeadRecords()` 清除（重新打开即视为首次）。
    private var records: [WindowRecord] = []
    private var pollCount = 0
    /// 最近一次由本服务写入 AXPosition 的时间；用于把「我们自己挪窗口」排除在用户手动移动之外。
    private var lastAutoWrite = Date.distantPast
    /// 最近一次观察到「系统边缘动画」（光标已松开且窗口尺寸在变，横向 / 纵向都算）的时刻。
    /// 用它加安静期把整段动画串成一个会话，避免只看单轮尺寸差时漏掉缓动收尾的帧。
    private var lastSizeChangeAt = Date.distantPast

    private var isDragging = false
    /// 最近一次「按下 / 拖动」事件时间；leftMouseUp 丢失时用于兜底结束拖拽会话。
    private var lastDragEventAt = Date.distantPast
    /// 最近一次明确收到松手事件的时刻；跨屏居中要等一小段稳定期再执行。
    private var releasedAt = Date.distantPast
    /// 拖动期间发生过跨屏：挂起居中动作，直到明确松手后再执行。
    /// 有了它，跨屏居中不再依赖「拖动中不更新 lastScreenID」这种隐式状态技巧。
    private var pendingCrossScreen = false
    /// 本次鼠标按下会话是否为「拉伸」（尺寸相对按下时变了），区别于「移动窗口」。
    private var isResizing = false
    private var dragStartFrame: CGRect?
    /// 一次拖拽松手后的待判定信息（哪个窗口、按下时的帧、是不是拉伸）。下一轮轮询再判定，
    /// 避免拖动过程中每一帧都被当成一次「用户手动移动」。
    private var pendingMoveCheck: MoveCheck?
    private var inSnapZone = false
    private var pendingSnap = false
    /// 最近一次「进 / 出磁吸范围」反馈的时间，用于边界抖动冷却。
    private var lastBoundaryHapticAt = Date.distantPast
    /// 连续读不到焦点窗口的轮数（配合 `emptyFocusGrace` 区分瞬时 AX 失败与窗口真的关闭）。
    private var emptyFocusCount = 0

    private init() {}

    // MARK: - 开关

    /// 由 App 启动（读偏好）和设置里的开关（即时）共同调用。
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on { start() } else { stop() }
    }

    /// 用户显式请求授权时调用（点开关 / 点设置里的「去授权」）。
    /// 启动与轮询一律不主动弹框：未授权时静默等待，用户勾选后自动接管。
    func requestPermission() {
        guard !AXIsProcessTrusted() else { return }
        let now = Date()
        guard now.timeIntervalSince(lastPermissionPromptAt) > 5 else { return }
        lastPermissionPromptAt = now
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as CFString
        let dict: [AnyHashable: Any] = [promptKey: kCFBooleanTrue!]
        _ = AXIsProcessTrustedWithOptions(NSDictionary(dictionary: dict) as CFDictionary)
    }

    private func start() {
        clearState()
        guard AXIsProcessTrusted() else {
            // 未授权：只做低频探测。此时任何 AX 读写都会触发系统授权弹窗，必须完全不碰。
            beginAwaitingPermission()
            return
        }
        beginPolling()
    }

    /// 等用户去系统设置勾选「辅助功能」。期间每秒只问一次 `AXIsProcessTrusted()`（不弹框），
    /// 授权到位后自动升级为正常轮询，无需重启 App。
    private func beginAwaitingPermission() {
        timer?.invalidate()
        timer = nil
        permissionTimer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, self.enabled, AXIsProcessTrusted() else { return }
            self.permissionTimer?.invalidate()
            self.permissionTimer = nil
            self.clearState()
            self.beginPolling()
            NotificationCenter.default.post(name: .toolboxAccessibilityDidChange, object: nil)
        }
        RunLoop.main.add(t, forMode: .common)
        permissionTimer = t
    }

    private func beginPolling() {
        // 单次定时器自续：每轮结束后按「当前是否需要快节奏」决定下一轮间隔。
        lastInteractionAt = Date()
        scheduleNextPoll()

        // 全局鼠标事件（只读）：拖动中判磁吸、松开时判吸附；并把轮询拉回快节奏。
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            self?.handleMouse(event.type)
        }

        // 应用切换时立刻检查一次，不必等下一个轮询周期。
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.lastInteractionAt = Date()
            self.poll()
        }
        // 显示器增减 / 分辨率变化同理：立刻按新布局重算一次并保持短时快轮询。
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.lastInteractionAt = Date()
            self.poll()
        }
    }

    /// 安排下一轮轮询。快节奏（0.1s）= 用户交互中 / 状态机有待办（拖拽、挂起吸附、焦点读不到等）；
    /// 空闲（无交互、无待办）降到 1s 心跳：此时窗口几何不会自己变，1s 只用于兜底发现
    /// 非交互引起的窗口切换 / 关闭。
    private func scheduleNextPoll() {
        let fast = wantsFastPolling
        let t = Timer(timeInterval: fast ? pollInterval : idlePollInterval, repeats: false) { [weak self] _ in
            guard let self, self.enabled, self.timer != nil else { return }
            self.timer = nil
            self.poll()
            // poll 内可能已 stop + 转入未授权探测：此时不能再续定时器。
            guard self.enabled, self.permissionTimer == nil, self.timer == nil else { return }
            self.scheduleNextPoll()
        }
        t.tolerance = fast ? 0.01 : 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private var wantsFastPolling: Bool {
        if isDragging || isPointerHeld || pendingCrossScreen || pendingSnap || pendingMoveCheck != nil {
            return true
        }
        if emptyFocusCount > 0 || isResizing { return true }
        if Date().timeIntervalSince(lastInteractionAt) < fastPollHold { return true }
        if Date().timeIntervalSince(lastSizeChangeAt) < edgeAnimationQuietPeriod { return true }
        return false
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        if let observer = activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            activationObserver = nil
        }
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
        clearState()
    }

    private func clearState() {
        // 关闭 #01-1 / 清状态时立即停掉离散居中 chaser，避免窗口停在半路继续滑动。
        WindowManager.stopCentering()
        lastWindow = nil
        lastFrame = nil
        lastScreenID = ""
        wasCentered = false
        records.removeAll()
        pollCount = 0
        isDragging = false
        lastDragEventAt = Date.distantPast
        releasedAt = Date.distantPast
        pendingCrossScreen = false
        isResizing = false
        dragStartFrame = nil
        pendingMoveCheck = nil
        inSnapZone = false
        pendingSnap = false
        bundleIDByPID.removeAll()
        lastBoundaryHapticAt = Date.distantPast
        lastSizeChangeAt = Date.distantPast
        emptyFocusCount = 0
    }

    /// 光标是否仍按着（拖拽会话进行中）——所有「自动居中」写入都用这个判据，不再直接用 `isDragging`。
    ///
    /// 1. 事件层：收到 `leftMouseDown` 到 `leftMouseUp` 之间为按住状态；
    ///    `leftMouseDragged` 会补记会话（系统级拖移可能不给到 down）。
    /// 2. 硬件层：`NSEvent.pressedMouseButtons` 的位 0 是左键，直接问系统当前是否真的按着。
    ///    这样即使 down / up 事件有遗漏，拖动中也不会被误判成「已松手」而提前居中。
    private var isPointerHeld: Bool {
        if isDragging { return true }
        return (NSEvent.pressedMouseButtons & 1) != 0
    }

    // MARK: - 焦点窗口与排除名单

    /// 「忽略的 App」对某个窗口的判定结果。
    /// - `.skip`：列表里勾了「自适应居中」→ 整个服务透明跳过（与系统浮层同一处理）。
    /// - `.listed`：列表里没勾 → 正常参与，且**豁免面积规则**（列表是显式设定，优先级更高）。
    /// - `.unlisted`：不在列表 → 沿用「忽略自适应居中的窗口面积」规则。
    private enum TrackingRule { case skip, listed, unlisted }

    private func trackingRule(for window: AXUIElement) -> TrackingRule {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
              let rule = Preferences.ignoredApp(for: id) else { return .unlisted }
        return rule.skipAdaptiveCenter ? .skip : .listed
    }

    /// 取当前焦点窗口；系统浮层、被忽略的 App、以及（未列入列表的）小窗口都返回 nil。
    /// 先在应用级判一次，保证鼠标事件路径（磁吸 / 震动）在浮层期间同样不参与；
    /// 鼠标路径也必须跳过小窗口，否则调度中心里仍会写位置 / 误震动。
    /// 面积判定走 `WindowManager.isIgnoredByArea(_:for:)`，这里只传 `.adaptiveCenter`。
    /// 「忽略自适应居中的窗口面积」与「忽略复位的窗口面积」互相独立；后者现在只约束
    /// 自动复位（#01-3），手动点复位按钮（#01-2）不看面积阈值（2026-12-11）。
    private func trackedWindow() -> AXUIElement? {
        if isExcludedFocusedApp() { return nil }
        guard let window = WindowManager.focusedWindow(), !isExcludedApp(window) else { return nil }
        switch trackingRule(for: window) {
        case .skip:
            return nil
        case .listed:
            break   // 显式列出的 App：由例外列表决定，面积规则不再叠加
        case .unlisted:
            if let frame = WindowManager.getFrame(window),
               WindowManager.isIgnoredByArea(frame, for: .adaptiveCenter) { return nil }
        }
        return window
    }

    /// **前置**判定：当前「系统级 AX 焦点应用」是否属于排除名单。
    /// 必须在取窗口之前做 —— 浮层弹出 / 消失时可能拿不到焦点窗口，若只依赖窗口归属，
    /// `poll` 会走「读不到窗口」分支清空状态，焦点恢复后原窗口就被误判为「首次激活」而居中。
    private func isExcludedFocusedApp() -> Bool {
        let system = AXUIElementCreateSystemWide()
        var appRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
           let appRef {
            var pid: pid_t = 0
            if AXUIElementGetPid(appRef as! AXUIElement, &pid) == .success,
               let app = NSRunningApplication(processIdentifier: pid), isExcluded(app) {
                return true
            }
        }
        // 前台 App 兜底：某些浮层不改变 AX 焦点应用，但会短暂成为前台 App。
        if let front = NSWorkspace.shared.frontmostApplication, isExcluded(front) {
            return true
        }
        return false
    }

    /// 按「窗口子角色」+「窗口 AX 元素所属进程」+「前台 App」三层识别。
    /// 说明：cmd+空格 的搜索框 `subrole = AXSystemDialog`、所属进程是 `com.apple.campo`（Siri），
    /// 而 `frontmostApplication` 仍是原 App —— 所以单看前台 App、或只列 `com.apple.Spotlight` 都会漏判。
    private func isExcludedApp(_ window: AXUIElement) -> Bool {
        // 统一浮层判据：AXSystemDialog、Quick Look 预览面板、Finder 下非主窗口等。
        if WindowManager.isSystemOverlay(window) { return true }
        var pid: pid_t = 0
        if AXUIElementGetPid(window, &pid) == .success,
           let app = NSRunningApplication(processIdentifier: pid), isExcluded(app) {
            return true
        }
        if let front = NSWorkspace.shared.frontmostApplication, isExcluded(front) {
            return true
        }
        return false
    }

    /// 浮层 / AX 瞬时读不到窗口时对状态机保持透明：只丢弃待处理的鼠标动作，
    /// `lastWindow` / `lastFrame` / `wasCentered` / `records` 一律不动。
    private func skipTransiently() {
        pendingSnap = false
        pendingMoveCheck = nil
        inSnapZone = false
    }

    private func isExcluded(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? ""
        if Self.excludedBundleIDs.contains(id) || Self.excludedAppNames.contains(name) { return true }

        let lowerID = id.lowercased()
        let lowerName = name.lowercased()
        // 模糊兜底：不同 macOS 版本里这些浮层的进程名 / bundle ID 可能带后缀，或改成中文名。
        if lowerID.contains("spotlight") || lowerName.contains("spotlight") || name.contains("聚焦")
            || lowerID.contains("controlcenter") || lowerID.contains("notificationcenter")
            || name.contains("控制中心") || name.contains("通知中心") {
            return true
        }

        // 通用规则（覆盖名单之外）：系统自带、且「不出现在 Dock」的进程
        // （activationPolicy = accessory / prohibited），一律按系统级临时浮层处理。
        // 排除依据：控制中心、通知中心、SystemUIServer、MenuBarAgent、Dock、Siri、
        // WindowManager、TextInputMenuAgent 等全部命中；访达 / 系统设置等 regular 系统 App
        // 不受影响；装在 /Applications 的第三方菜单栏工具也不受影响，仍按普通窗口居中。
        if app.activationPolicy != .regular,
           let path = app.bundleURL?.path, path.hasPrefix("/System/") {
            return true
        }
        return false
    }

    // MARK: - 轮询：激活 / 跨屏 / 拖边对边联动

    private func poll() {
        guard enabled else { return }
        // 授权被撤销（或系统重置了 TCC）：立刻停掉轮询，转回低频探测。
        // 否则每一轮未授权的 AX 访问都会让系统再弹一次「设备控制和数据访问」。
        guard AXIsProcessTrusted() else {
            stop()
            guard enabled else { return }
            beginAwaitingPermission()
            return
        }
        // 万一 leftMouseUp 丢失（系统级拖移 / 拖动锁定），结束拖拽会话；
        // 是否真的松手仍由 isPointerHeld 的硬件按键状态判定，按住不动不会被误判。
        if isDragging && Date().timeIntervalSince(lastDragEventAt) > dragSessionTimeout {
            isDragging = false
            isResizing = false
            dragStartFrame = nil
        }
        // 前置判定：浮层（控制中心 / 通知中心 / 聚焦 / Siri 等）在取窗口之前就跳过。
        // 命中时对状态机完全透明 —— 只丢弃待处理的鼠标动作，其它状态一律不动，
        // 关掉浮层回到原窗口时不会被误判为「窗口切换」而重新居中。
        if isExcludedFocusedApp() {
            // 浮层期间视为「焦点正常存在」，不要把之前的瞬时 AX 失败累计进清空计数。
            emptyFocusCount = 0
            skipTransiently()
            return
        }

        guard let window = WindowManager.focusedWindow() else {
            // 浮层切换 / 应用切换瞬间系统级 AX 焦点应用会短暂读不到（返回 cannotComplete）。
            // 连续 emptyFocusGrace 轮都读不到才按「窗口真的关了」清空状态；
            // 否则短暂失败也清空，焦点恢复后就会把原窗口当成首次激活居中。
            emptyFocusCount += 1
            if emptyFocusCount >= emptyFocusGrace {
                lastWindow = nil
                lastFrame = nil
                wasCentered = false
            }
            skipTransiently()
            return
        }
        emptyFocusCount = 0

        // 第二层：窗口本身是系统面板，或属于排除进程时同样透明跳过。
        guard !isExcludedApp(window) else {
            skipTransiently()
            return
        }

        // 第三层：「忽略的 App」优先于面积规则。勾了「自适应居中」的条目透明跳过；
        // 没勾的（如默认 iPhone 镜像）正常参与，不再受「忽略自适应居中的窗口面积」限制。
        let rule = trackingRule(for: window)
        if case .skip = rule {
            skipTransiently()
            return
        }

        guard let frame = WindowManager.getFrame(window),
              let screen = screen(for: frame) else {
            lastWindow = nil
            lastFrame = nil
            wasCentered = false
            return
        }

        // 小窗口（调度中心缩略窗口 / 系统小浮层 / 最小化窗口等）：
        // 整个服务透明跳过 —— 不写位置、不补偿、不吸附、不震动；
        // lastWindow / lastFrame / records 一律不动，退出调度中心回到原窗口时
        // 不会被误判为「首次激活」而居中。
        // 只对「未列入例外列表」的 App 生效：列表里的由例外规则显式决定（见 TrackingRule）。
        // 阈值只取「忽略自适应居中的窗口面积」，与复位那条互不影响。
        if case .unlisted = rule {
            if WindowManager.isIgnoredByArea(frame, for: .adaptiveCenter) {
                skipTransiently()
                return
            }
        }

        let center = visibleCenter(of: screen)
        let sid = screenID(screen)
        let centeredNow = isCentered(frame, center: center)
        let rec = record(for: window)

        // 固定宽度窗口（横向不可拉伸，实测如「设置」）：**完全不参与自适应居中**。
        // 这类窗口居中没有任何意义 —— 它不会被拉伸、也不该被搬到屏幕中间；只要本服务
        // 动它一下，用户看到的就是「打开设置时窗口多余地往左飘一下」（2026-12-08 实录：
        // 首次激活居中 / 磁吸吸附都会把它从系统给的偏侧位置平移到正中）。
        // 结论来自 #01-2 按轴探测的缓存（`Preferences.horizontallyFixedApps`）；
        // 本服务自己不能探测 —— 探测要写 AXSize，而 #01-1 只允许写 AXPosition。
        // 这一轮只把状态对齐到实际帧（lastFrame / wasCentered），不写任何几何。
        if let fixedBundleID = bundleID(for: window),
           Preferences.isHorizontallyFixed(fixedBundleID) {
            commit(window: window, frame: frame, screenID: sid, center: center)
            return
        }

        // #01-1 离散居中的平滑 chaser 正在移动这扇窗口：整轮让路。
        // chaser 每 60Hz 写位置，poll 若照常判定，读到的全是中间帧——会误触发
        // 「用户手动移动」兜底（把自动居中当成用户摆的）或重复触发居中把动画拽住。
        // chaser 完成回调里 commit 目标帧，之后 poll 读到的帧与状态一致，自然恢复。
        if WindowManager.isCentering(window) { return }

        // 定期清理已销毁窗口的记录。活跃窗口的记录一直保留（不管多久没激活），
        // 否则「用户固定在一侧」的窗口会被时间清掉、下次又被当成首次。
        pollCount += 1
        if pollCount % 50 == 0 { pruneDeadRecords() }
        // 水平（左右）补偿每轮都允许；垂直（上下）每 6 轮才允许写一次 y（≈600ms）。
        // 降频只服务于「用户按住鼠标拉伸」；系统自己的边缘动画由下面的整轮门禁接管。
        let allowVerticalCompensation = pollCount % verticalCompensationDivisor == 0
        // 相对上一轮尺寸是否在变：系统双击上 / 下边缘（改高度）或左 / 右边缘（改宽度）后
        // 会自己跑一段动画，每轮尺寸都在变。用 lastFrame（上一轮帧，本轮 commit 尚未写入）判定，
        // 不新增持久状态。横向与纵向必须一起看 —— 只判高度时，横向动画期间每轮的
        // 水平居中补偿都会写 x，把系统的拉伸动画拽住。
        let heightChanging = lastFrame.map { abs($0.height - frame.height) > 1 } ?? false
        let widthChanging = lastFrame.map { abs($0.width - frame.width) > 1 } ?? false
        // 系统边缘动画 = 光标确实已松开 + 尺寸在变（横向 / 纵向任一）。
        // 以硬件左键状态 isPointerHeld 为准，不再依赖 isResizing：双击边缘时它可能残留 true，
        // 会让基于 !isResizing 的判据失效；用户按住鼠标拉伸时 isPointerHeld 必为真，不进门禁。
        let systemEdgeAnimation = !isPointerHeld && (heightChanging || widthChanging)
        if systemEdgeAnimation { lastSizeChangeAt = Date() }
        // 安静期把动画全程（含缓动收尾时尺寸差 <1pt 的帧）串成一个会话；
        // 会话内整轮不写任何窗口几何，见下面的门禁。
        let edgeAnimationActive =
            Date().timeIntervalSince(lastSizeChangeAt) < edgeAnimationQuietPeriod

        // 松手后判定「用户是否手动把窗口挪离了中心」：以按下时的帧为基准，
        // 且只认被拖动的那一个窗口；拉伸不改变定位意图，不参与判定。
        if let check = pendingMoveCheck, !isPointerHeld {
            pendingMoveCheck = nil
            let sizeSame = abs(check.start.width - frame.width) <= 1
                && abs(check.start.height - frame.height) <= 1
            let movedFar = abs(check.start.origin.x - frame.origin.x) > manualMoveTolerance
                || abs(check.start.origin.y - frame.origin.y) > manualMoveTolerance
            if sameWindow(check.window, window), !check.resizing, sizeSame, movedFar {
                // 停在中心或磁吸范围内 ⇒ 用户仍想要居中；停在一侧 ⇒ 尊重这个位置。
                let nearCenter = centeredNow || isInSnapZone(frame, center: center, screen: screen)
                rec.userPositioned = !nearCenter
            }
        }

        // ── 系统边缘动画会话门禁（横向 / 纵向统一） ──────────────────
        // 双击上 / 下边缘（改高度）或左 / 右边缘（改宽度）后，系统自己跑动画把那一端顶到
        // 可见区边缘。下面这些分支都会写完整两轴 AXPosition：
        //   · pendingSnap（双击松手时窗口本就在中心范围内 → 被误判为吸附）
        //   · pendingCrossScreen、分支 1 / 2 的激活 / 跨屏居中
        //   · 分支 3 的水平居中补偿（每轮写 x）
        // 任意一个都能把系统动画拽住；横向动画尤其会被每轮的 x 补偿反复拉回中心。
        // 因此会话内整轮不写几何，只更新轮询状态；挂起的吸附是双击误触发，直接丢弃；
        // 跨屏挂起保留到会话结束后的下一轮再执行。
        if edgeAnimationActive {
            pendingSnap = false
            commit(window: window, frame: frame, screenID: sid, center: center)
            return
        }

        // 拖动中跨屏被挂起 → 只有明确松手（并等一小段稳定期）后才补一次居中。
        // 用松手后重新读到的最终帧，而不是拖动中的中间帧；这是「跨屏居中」的唯一执行点。
        if pendingCrossScreen, !isPointerHeld,
           Date().timeIntervalSince(releasedAt) >= releaseGrace {
            pendingCrossScreen = false
            // 松手时窗口确实停在另一块屏幕才居中；又拖回原屏则尊重用户摆好的位置。
            if sid != lastScreenID {
                pendingSnap = false
                pendingMoveCheck = nil
                rec.userPositioned = false
                let moved = smoothMoveToCenter(window, frame: frame, center: center,
                                               screenID: sid)
                commit(window: window, frame: moved, screenID: sid, center: center)
                return
            }
        }

        // 松开时落在磁吸范围：下一轮再吸附，等 AX 写入最终位置后更准。
        if pendingSnap && !isPointerHeld {
            pendingSnap = false
            pendingMoveCheck = nil
            pendingCrossScreen = false
            rec.userPositioned = false   // 用户主动吸附到中心 ⇒ 恢复「允许激活居中」
            let dx = center.x - frame.width / 2 - frame.origin.x
            let dy = center.y - frame.height / 2 - frame.origin.y
            Diag.log("adaptiveCenter snap fire: dist=(\(String(format: "%.1f", dx)), \(String(format: "%.1f", dy))) anim=\(Preferences.adaptiveCenterAnimation) step=\(Preferences.adaptiveCenterStepPt)")
            let moved = smoothMoveToCenter(window, frame: frame, center: center,
                                           screenID: sid)
            commit(window: window, frame: moved, screenID: sid, center: center)
            return
        }

        let windowChanged = !sameWindow(lastWindow, window)
        let screenChanged = lastWindow != nil && sid != lastScreenID
        let sizeChanged = lastFrame.map {
            abs($0.width - frame.width) > 1 || abs($0.height - frame.height) > 1
        } ?? false

        // 用户正按住鼠标拖窗口边缘（改尺寸）。`isResizing` 由鼠标事件路径判定，
        // 但它在「尺寸刚变、还没收到下一次 dragged」的那一拍可能还是 false，
        // 所以叠加「光标按着 + 本轮尺寸相对上一轮在变」兜住第一拍 —— 否则这一拍不补偿，
        // 锚点会被已经偏掉的帧带歪。纯拖动窗口位置（尺寸不变）不会被误判成拖边。
        let userEdgeResizing = isPointerHeld && (isResizing || sizeChanged)

        // 光标还按着且已跨到另一块屏幕：只挂起，不写任何位置。
        // 拖动全程（包括停在半空对准位置）都不写，避免窗口跟着被拽向新屏中心。
        if isPointerHeld && !windowChanged && screenChanged {
            pendingCrossScreen = true
        }

        // 兜底：键盘快捷键 / 窗口管理工具造成的移动没有鼠标拖拽事件。
        // 同一窗口尺寸不变却明显偏离中心，也视为用户手动定位；排除本服务刚写入位置的
        // 短时间内，避免把 AX 写入误差或系统夹断当成用户移动；跨屏交给下面的分支处理。
        if !windowChanged, let prev = lastFrame,
           abs(prev.width - frame.width) <= 1, abs(prev.height - frame.height) <= 1,
           !isPointerHeld, !centeredNow, sid == lastScreenID,
           (abs(prev.origin.x - frame.origin.x) > manualMoveTolerance
            || abs(prev.origin.y - frame.origin.y) > manualMoveTolerance),
           Date().timeIntervalSince(lastAutoWrite) > 0.3 {
            rec.userPositioned = true
        }

        var result = frame
        if windowChanged {
            // 1) 首次激活（记录里 userPositioned 为 false）→ 自动居中。
            // 用户已把这个窗口固定在某一侧时，再怎么切换激活都不打扰它；拖动中不打断。
            if !rec.userPositioned && !centeredNow && !isPointerHeld {
                // 刚打开的窗口只做「平移居中」，绝不在此刻改尺寸。
                // 优先级：先居中，后自动对齐宽度 —— 宽度对齐是用户手动点复位（#01-2）
                // 才做的事，不能由「窗口刚出现」触发。此前这里会在新窗口 + 垂直铺满时
                // 调 straightenToRememberedMode 把窗口拉伸到记忆模式的目标宽度（宽模式
                // 就是整个可见宽度），系统只是把窗口摆到一侧，却被当成「需要摆正」拉到最宽。
                // 台前调度挤偏留下的左右缝隙，交给用户显式复位，不再自动拉伸。
                result = smoothMoveToCenter(window, frame: frame, center: center,
                                            screenID: sid)
            }
        } else if screenChanged && !pendingCrossScreen {
            // 2) 移动到另一块屏幕：只在光标松开后居中。拖动中由 pendingCrossScreen 挂起，
            //    这里既不写位置、也不改「用户定位」标记（避免拖动中被清掉）。
            //    换屏是新的布局意图，松手后清掉上一块屏上「固定在一侧」的标记。
            //    **pendingCrossScreen 挂起期间本分支必须让路**：否则松手后第一轮轮询
            //    （releaseGrace 之前）就会用松手瞬间的中间帧居中，并把 lastScreenID 写成
            //    新屏——等宽限期过完，跨屏挂起路径发现 sid == lastScreenID 直接跳过，
            //    releaseGrace 的「等稳定帧再居中」设计被整体架空。键盘 / 工具移动窗口
            //    跨屏时 pendingCrossScreen 不会被置位，仍走本分支立即居中。
            if !isPointerHeld {
                if !centeredNow {
                    result = smoothMoveToCenter(window, frame: frame, center: center,
                                                screenID: sid)
                }
                rec.userPositioned = false
            }
        } else if wasCentered && (sizeChanged || isResizing)
                    && (!isPointerHeld || isResizing || userEdgeResizing) {
            // 3) 锁定中心式拉伸 = 用户拖边时「对边联动」。
            //    门禁：只有窗口位于屏幕正中心（wasCentered，±2pt）时才联动。
            //    2026-12-08 曾放宽为 `wasCentered || userEdgeResizing`，让偏侧窗口
            //    （被 #01-2 忽略、常年停在侧边的 App）拖边也能联动；2026-12-10 按用户决定撤销：
            //    窗口没吸附在中心时通常是分屏 / 自由调尺寸的意图，对边联动会妨碍把窗口
            //    调到理想位置。偏侧窗口拖边现在退化为普通拉伸（只有被拖那条边动）。
            //    自动拉伸（系统双击边缘顶到头、App 自己改尺寸）没有鼠标按住，同样只在居中时补偿。
            //    纯移动窗口（尺寸没变、isResizing=false）在光标按着时一律不补偿，避免拖动中被写回中心；
            //    第三条件保留 userEdgeResizing 仅为居中窗口「尺寸刚变、isResizing 还没更新」那一拍兜底。
            //
            //    锚点固定锁屏幕可见区中心（门禁保证进入时必为居中窗口）。
            //    非中心的 resizeAnchor 分支随门禁收紧已删除。
            let lockCenter: CGPoint = center
            // 垂直方向两层保护（此处只会是「用户按住鼠标的拉伸」；系统边缘动画已在上面的
            // 会话门禁整轮 return，根本走不到这里）：
            //   ① 降频：每 6 轮（≈600ms）才允许写一次 y，水平仍每轮补偿；
            //   ② 贴边保护：某一端已顶到可见区边缘时这一轮连 y 都不写，只保持水平居中。
            // !systemEdgeAnimation 保留作双保险，防止门禁边界条件被改动后漏判。
            let adjustVertical = allowVerticalCompensation
                && !systemEdgeAnimation
                && !isVerticallyEdgeSnapped(frame, screen: screen)
            result = moveToCenter(window, frame: frame, center: lockCenter,
                                  adjustVertical: adjustVertical)
        }

        commit(window: window, frame: result, screenID: sid, center: center)
    }

    private func commit(window: AXUIElement, frame: CGRect, screenID: String, center: CGPoint) {
        lastWindow = window
        lastFrame = frame
        // 光标按着时保留旧的屏幕 ID：松手后仍能判定为「跨屏」，供挂起的居中动作补上。
        if !isPointerHeld { lastScreenID = screenID }
        wasCentered = isCentered(frame, center: center)
    }

    // MARK: - 每窗口记录

    /// 进程 → Bundle ID 缓存（按 pid 记一次即可，App 运行期间不会变）。
    /// 每轮轮询都查一次 `NSRunningApplication` 太浪费，这里只查首次。
    private var bundleIDByPID: [pid_t: String] = [:]

    private func bundleID(for window: AXUIElement) -> String? {
        guard let pid = Diag.windowPID(window) else { return nil }
        if let cached = bundleIDByPID[pid] { return cached.isEmpty ? nil : cached }
        let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        bundleIDByPID[pid] = bid
        return bid.isEmpty ? nil : bid
    }

    /// 按「稳定身份」查找记录：优先 CGWindowID（跨链路 / 跨 AX 实例稳定，见
    /// `WindowManager.windowID`），取不到 ID 时回退 `CFEqual`。
    ///
    /// 背景（2026-12-31）：systemwide AX 焦点查询常态失败（-25212）时 `focusedWindow()`
    /// 在主链路与前台 App 兜底链路间切换，加上 Electron（微信开发者工具）AX 节点重建，
    /// 同一窗口会拿到 `CFEqual` 不等的实例 —— 旧实现按实例查记录会查不到，导致
    /// 「用户已手动定位」标记丢失，点击窗口就被当成首次激活重新居中。
    /// 命中已有记录时顺带把 `window` 刷新为新实例，避免长期持有失效元素。
    private func record(for window: AXUIElement) -> WindowRecord {
        let id = WindowManager.windowID(window)
        if let rec = records.first(where: { rec in
            if let rid = rec.windowID, let id { return rid == id }
            return CFEqual(rec.window, window)
        }) {
            rec.window = window
            return rec
        }
        let rec = WindowRecord(window, windowID: id)
        records.append(rec)
        return rec
    }

    /// 只清理「窗口已销毁」的记录；仍然活着的窗口（哪怕很久没激活）一律保留，
    /// 否则「固定在一侧」的窗口会被时间清掉、下次激活又被当成首次。
    private func pruneDeadRecords() {
        records.removeAll { rec in
            var value: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(rec.window, kAXRoleAttribute as CFString, &value)
            // 只在明确判定「元素已失效」时清除；App 忙 / 权限临时失败等其它错误一律保留。
            return err == .invalidUIElement
        }
        // 记录异常增长时，把所有「读不到属性」的一并清掉，但保留仍能正常读取的活跃窗口。
        if records.count > 200 {
            records.removeAll { rec in
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(rec.window, kAXRoleAttribute as CFString, &value) != .success
            }
        }
    }

    // MARK: - 鼠标：磁吸与震动

    private func handleMouse(_ type: NSEvent.EventType) {
        guard enabled else { return }
        // 任何鼠标按键事件都意味着用户正在交互：保持快轮询（拖拽、松手吸附、边缘动画）。
        lastInteractionAt = Date()
        switch type {
        case .leftMouseDown:
            isDragging = true
            lastDragEventAt = Date()
            isResizing = false
            // AX 瞬时失败时用上一轮帧兜底：拿不到起点会让松手后的「用户手动定位」
            // 判定整个失效，拖到一侧的窗口仍会在下次激活时被居中。
            let start = currentFrame() ?? lastFrame
            dragStartFrame = start
            inSnapZone = snapZoneBaseline(start)
        case .leftMouseDragged:
            // 系统级拖移（触控板三指拖移、拖动锁定等）可能不给到 leftMouseDown：
            // 补记拖拽会话，否则整个拖动过程会被当成「已松手」而提前居中、产生漂移。
            if !isDragging {
                isDragging = true
                isResizing = false
                let start = currentFrame() ?? lastFrame
                dragStartFrame = start
                inSnapZone = snapZoneBaseline(start)
            }
            lastDragEventAt = Date()
            updateSnapZone()
        case .leftMouseUp:
            // 拉伸会话不算「吸附到中心」：窗口本来就在中心范围内时 inSnapZone 为 true，
            // 双击边缘松手会误设 pendingSnap，下一轮就在系统动画刚开始时把 y 写回中心
            // （这是动画被打断的原因之一）。无 dragged 的纯双击由 poll 里的动画门禁再兜一层。
            if inSnapZone && !isResizing { pendingSnap = true }
            // 把这次拖拽的起点留给下一轮轮询判定「用户是否手动挪离中心」。
            // trackedWindow() 瞬时失败（AX cannotComplete 常态化）时退回 focusedWindow()：
            // 消费端会用 sameWindow（CGWindowID 优先）校验，多取到的元素不会错标别的窗口。
            if let start = dragStartFrame,
               let w = trackedWindow() ?? WindowManager.focusedWindow() {
                pendingMoveCheck = MoveCheck(window: w, start: start, resizing: isResizing)
            }
            isDragging = false
            lastDragEventAt = Date.distantPast
            releasedAt = Date()   // 挂起的跨屏居中等这一刻之后再稳定一小段时间执行
            isResizing = false
            // 会话结束就重置；下次按下会用窗口当时的实际位置重新取基准。
            inSnapZone = false
            dragStartFrame = nil
        default:
            break
        }
    }

    /// 拖动过程中实时判断窗口是否**跨越**中心磁吸范围的边界。
    /// 进入或离开都触发一次触控板反馈（强度由设置里的三档决定）—— 用户要的是「知道现在它离开范围了」，
    /// 而不是只在靠近中心时有提示。判定只看窗口帧，与窗口是否已居中、是否被锁定、
    /// 是否被记录为「用户定位」都无关。
    private func updateSnapZone() {
        guard let frame = currentFrame(), let screen = screen(for: frame) else { return }
        // 尺寸相对按下时变了 ⇒ 这是拉伸窗口，不是「拖动窗口靠近中心」，不做磁吸 / 震动。
        let baseline = dragStartFrame ?? lastFrame
        if let start = baseline,
           abs(start.width - frame.width) > 1 || abs(start.height - frame.height) > 1 {
            isResizing = true
            return
        }
        isResizing = false
        let inside = isInSnapZone(frame, center: visibleCenter(of: screen), screen: screen)
        if inside != inSnapZone {
            // 冷却只挡边界抖动造成的连震；状态无论是否震动都跟着更新，
            // 否则下一次判定会基于过期状态，出现漏报或重复报。
            let now = Date()
            let gap = now.timeIntervalSince(lastBoundaryHapticAt)
            Diag.log("haptic boundary cross: \(inSnapZone)->\(inside) gap=\(String(format: "%.3f", gap))s cooldown=\(hapticBoundaryCooldown)s")
            if gap >= hapticBoundaryCooldown {
                fireSnapHaptic()
                lastBoundaryHapticAt = now
            }
        }
        inSnapZone = inside
    }

    /// 拖拽开始时的范围基准：窗口此刻是否已落在中心磁吸范围内。
    private func snapZoneBaseline(_ frame: CGRect?) -> Bool {
        guard let frame, let screen = screen(for: frame) else { return false }
        return isInSnapZone(frame, center: visibleCenter(of: screen), screen: screen)
    }

    /// 触发一次范围边界反馈（进入或离开磁吸范围各一次）。
    ///
    /// 模式与脉冲数来自设置里的「震动强度」三档（见 `HapticStrength`），默认「轻」。
    /// 每次都重新取 `defaultPerformer`（Apple 要求：它会随输入设备 / 辅助功能设置 / 用户偏好变化）；
    /// 只在状态翻转（进 / 出边界）时调用一次，并受 `hapticBoundaryCooldown` 冷却。
    /// 进 / 出用同一个模式，不区分方向；拉伸窗口、系统级浮层与过小窗口不会误触发。
    /// - Note: Apple 文档提醒系统可能覆盖该调用 —— 例如用户没有触摸触控板时，
    ///   Force Touch 触控板不会提供反馈；无 Force Touch 硬件时完全无感，属正常降级。
    private func fireSnapHaptic() {
        performHaptic(Preferences.hapticStrength, source: "boundary")
    }

    /// 供设置面板「测试震动」调用：用中档反馈，验证本机触控板是否能产生触觉。
    /// 与边界反馈走同一条执行路径，只是强度固定为「中」、来源标记不同。
    func testHaptic() {
        performHaptic(.medium, source: "test")
    }

    /// 统一的触觉执行入口。
    ///
    /// 关键：Apple 规定 `perform` 只能在「响应用户主动操作」时调用。此前中 / 强档的
    /// 第二脉冲用 `asyncAfter` 延迟 80ms，脱离了当前事件上下文，会被系统抑制 ——
    /// 表现就是「选了中 / 强还是没感觉」。改为在同一同步块内连发，让系统自己排队。
    ///
    /// 系统仍可能整体覆盖调用（用户手指不在 Force Touch 触控板上、或没有触控板时），
    /// 这属于 Apple 的硬性行为，无法从代码绕过；设置面板已就地说明。
    private func performHaptic(_ strength: HapticStrength, source: String) {
        let performer = NSHapticFeedbackManager.defaultPerformer
        let pattern = strength.pattern
        Diag.log("haptic fire[\(source)]: strength=\(strength.rawValue) pattern=\(pattern.rawValue) pulses=\(strength.pulseCount) active=\(NSApp.isActive)")
        for _ in 0..<strength.pulseCount {
            performer.perform(pattern, performanceTime: .now)
        }
    }

    private func currentFrame() -> CGRect? {
        guard let window = trackedWindow() else { return nil }
        return WindowManager.getFrame(window)
    }

    // MARK: - 几何与屏幕

    /// 按窗口中心找到它所在的屏幕（与 `WindowManager` 一致的规则）。
    private func screen(for frame: CGRect) -> NSScreen? {
        let p = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
    }

    private func screenID(_ screen: NSScreen) -> String {
        NSStringFromRect(screen.frame)
    }

    /// 居中锚点：屏幕可见区中心（避开菜单栏 / Dock），与复位布局的中心一致。
    private func visibleCenter(of screen: NSScreen) -> CGPoint {
        CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
    }

    private func isCentered(_ frame: CGRect, center: CGPoint) -> Bool {
        abs(frame.midX - center.x) <= centerTolerance
            && abs(frame.midY - center.y) <= centerTolerance
    }

    private func isInSnapZone(_ frame: CGRect, center: CGPoint, screen: NSScreen) -> Bool {
        let v = screen.visibleFrame
        let ratio = Preferences.snapRatio
        return abs(frame.midX - center.x) <= v.width * ratio
            && abs(frame.midY - center.y) <= v.height * ratio
    }

    /// 窗口上 / 下端是否已有其一贴到可见区边缘（Cocoa 坐标，左下原点）。
    /// 命中说明系统正在执行「双击窗口边缘把那一端顶到边」，此时「拖边对边联动」这一轮
    /// 连 y 都不写，让系统动作完整保留。只写位置、不写尺寸。
    private func isVerticallyEdgeSnapped(_ frame: CGRect, screen: NSScreen) -> Bool {
        let v = screen.visibleFrame
        return abs(frame.maxY - v.maxY) <= verticalEdgeTolerance
            || abs(frame.minY - v.minY) <= verticalEdgeTolerance
    }

    /// 保持窗口实际尺寸，把中心移到锚点；只在位置真的不同时写 AXPosition。
    /// - Parameter adjustVertical: false 时只做水平（左右）补偿，y 保持系统当前值不动，
    ///   用于垂直降频 / 贴边保护；默认 true（激活居中、跨屏居中、磁吸吸附都完整居中）。
    /// - Returns: 调整后的帧（供状态记录用，避免下一轮重复触发）。
    @discardableResult
    private func moveToCenter(_ window: AXUIElement, frame: CGRect, center: CGPoint,
                              adjustVertical: Bool = true) -> CGRect {
        let moved = CGRect(x: center.x - frame.width / 2,
                           y: adjustVertical ? center.y - frame.height / 2 : frame.origin.y,
                           width: frame.width,
                           height: frame.height)
        guard abs(moved.origin.x - frame.origin.x) > 1
                || abs(moved.origin.y - frame.origin.y) > 1 else { return frame }
        WindowManager.setPosition(window, moved)
        lastAutoWrite = Date()
        return moved
    }

    /// 离散居中的平滑版：**瞬间设定目标**（保持尺寸、中心对齐锚点），由 #01-1 专用的
    /// PositionChaser 按「每帧步长」（`Preferences.adaptiveCenterStepPt`，默认 100pt）把
    /// 窗口对齐过去，追上即停、后台归零。只作用于松手后的一次性居中（首次激活/跨屏/磁吸）；
    /// 拖动跟手补偿必须走瞬移版 `moveToCenter`（平滑会让窗口滞后鼠标）。
    /// 「居中动画」开关关闭（或步长为 0）时直接瞬移到目标、立即返回目标帧，
    /// 行为回到平滑化之前的原版居中。
    /// - Returns: 平滑时返回触发时的原帧（chaser 完成回调里 commit 目标帧，期间 poll
    ///   整轮让路，所以不把中间帧写进状态机）；瞬移时返回目标帧（调用点照常 commit）。
    @discardableResult
    private func smoothMoveToCenter(_ window: AXUIElement, frame: CGRect,
                                    center: CGPoint, screenID: String) -> CGRect {
        let target = CGRect(x: center.x - frame.width / 2,
                            y: center.y - frame.height / 2,
                            width: frame.width, height: frame.height)
        // 已在目标容差内：不启 chaser，直接返回原帧（调用点照常 commit）。
        guard abs(target.origin.x - frame.origin.x) > 1
                || abs(target.origin.y - frame.origin.y) > 1 else { return frame }
        lastAutoWrite = Date()
        // 居中动画开关关闭：瞬移到目标并返回目标帧（调用点 commit 与 chaser 路径同构）。
        guard Preferences.adaptiveCenterAnimation else {
            WindowManager.setPosition(window, target)
            return target
        }
        WindowManager.smoothCenter(window, frame: frame, to: center,
                                   stepPt: CGFloat(Preferences.adaptiveCenterStepPt),
                                   abortIf: { [weak self] in self?.isPointerHeld ?? false },
                                   onFinish: { [weak self] finalFrame in
                                       // 追上目标：把状态机同步到最终帧，poll 之后读到的帧一致。
                                       guard let self else { return }
                                       self.lastAutoWrite = Date()
                                       self.commit(window: window, frame: finalFrame,
                                                   screenID: screenID, center: center)
                                   })
        return frame
    }

    private func sameWindow(_ a: AXUIElement?, _ b: AXUIElement) -> Bool {
        guard let a else { return false }
        // 稳定身份优先：同一窗口经不同 AX 链路 / Electron 节点重建后实例可能不等，
        // 但 CGWindowID 一致（见 record(for:) 的背景说明）。
        if let ia = WindowManager.windowID(a), let ib = WindowManager.windowID(b) {
            return ia == ib
        }
        return CFEqual(a, b)
    }
}

/// 一个窗口的「自动居中」状态记录（仅内存，随 app 退出 / 关闭开关清空）。
private final class WindowRecord {
    /// 最近一次取到的 AX 元素（可能随链路 / Electron 节点重建而变，仅作 AX 读写入口）。
    var window: AXUIElement
    /// 稳定身份：CGWindowID（创建时取，窗口生命周期内不变；取不到时为 nil）。
    let windowID: CGWindowID?
    /// 用户已手动把窗口挪离中心（固定在某一侧）：此后不再因「激活」而自动居中。
    /// 只有拖回中心附近、触发磁吸吸附、或换到另一块屏幕时才恢复。
    var userPositioned = false
    init(_ window: AXUIElement, windowID: CGWindowID?) {
        self.window = window
        self.windowID = windowID
    }
}

/// 一次拖拽松手后待判定的信息：哪个窗口、按下时的帧、这次是不是拉伸。
private struct MoveCheck {
    let window: AXUIElement
    let start: CGRect
    let resizing: Bool
}
