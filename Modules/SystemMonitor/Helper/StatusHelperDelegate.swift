import AppKit

/// 单个 #07 指标的 helper App 宿主。四个独立进程，各自持有一个 NSStatusItem，
/// 因此 macOS 把它们当四个独立 App 图标——可以各自 ⌘ 拖动排序、各自被系统隐藏。
final class StatusHelperDelegate: NSObject, NSApplicationDelegate {
    private let mainAppBundleID = "com.example.mactoolbox.app"
    private let kind: IndicatorKind
    private let metrics: SystemMetrics
    private var item: NSStatusItem?
    /// 低频采样：只发现数值变化 + 兜底读可见性，不重绘。
    /// CPU 视觉上每秒才变一次，其余三项 0.5s（用户 2026-12-11 定）。
    private var sampleInterval: TimeInterval { kind == .cpu ? 1.0 : 0.5 }
    private var sampleTimer: Timer?
    /// 数值变化时才存在的短动画 timer（10fps × 3 帧 ≈ 0.3s），静止时绝不创建。
    private var animationTimer: Timer?
    private var animationFrames = 0
    /// 上次真正画到图标上的实际值，用于判断「有没有变化」。
    private var lastDrawn: SystemMetrics.Snapshot?
    private var clickView: HelperClickView?
    private var rankingPopover: RankingPopoverController?

    init(kind: IndicatorKind) {
        self.kind = kind
        self.metrics = SystemMetrics(focus: kind)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 固定 autosaveName + 无障碍标识：让系统在重启后记住每个图标的位置，
        // 菜单栏管理器也能按名字区分这四个图标（而不是 Item-0/1/2/3）。
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = kind.bundleID
        item.button?.toolTip = kind.toolTip
        item.button?.setAccessibilityIdentifier(kind.bundleID)
        item.button?.setAccessibilityLabel(kind.label)
        self.item = item

        // 左键看排行，右键进 #07 设置；设置仍由主 App 统一管理。
        if let button = item.button {
            let view = HelperClickView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.onLeftClick = { [weak self] in
                guard let button = self?.item?.button else { return }
                self?.toggleRanking(anchor: button)
            }
            view.onRightClick = { [weak self] in self?.openSettings() }
            button.addSubview(view)
            self.clickView = view
        }

        applyVisibility()

        // 事件驱动绘制：低频轮询只用来发现「采样值变了」和兜底读开关；
        // 真正的位图重绘只在变化后的 0.3 秒短动画里发生，静止时 0 次/秒。
        let timer = Timer(timeInterval: sampleInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.sampleTimer = timer
    }

    /// 左键：本 helper 自己弹排行 popover（无关闭按钮、点外部自动关），不惊动主 App。
    private func toggleRanking(anchor: NSView) {
        if rankingPopover == nil { rankingPopover = RankingPopoverController(kind: kind) }
        rankingPopover?.toggle(relativeTo: anchor)
    }

    /// 右键：进主 App 的 #07 设置小窗。
    private func openSettings() {
        // 主 App 正常在跑（helper 就是它拉起的）：只发通知，不调 launchApplication，
        // 否则会触发 applicationShouldHandleReopen 再弹一次「Mac 工具箱设置」大窗。
        if NSRunningApplication.runningApplications(
            withBundleIdentifier: mainAppBundleID).isEmpty {
            // 异常兜底：主 App 崩溃留下孤儿 helper 时才拉起，等它注册通知后再发。
            NSWorkspace.shared.launchApplication(
                withBundleIdentifier: mainAppBundleID,
                options: [], additionalEventParamDescriptor: nil, launchIdentifier: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.postOpenSettings()
            }
        } else {
            postOpenSettings()
        }
    }

    /// 通知主 App 弹 #07 设置浮窗，object 是要停留的页签序号（字符串）。
    private func postOpenSettings() {
        DistributedNotificationCenter.default().post(
            name: Notification.Name(StatusBridge.openSettingsNotification),
            object: String(kind.tabIndex))
    }

    private func applyVisibility() {
        let enabled = StatusBridge.isEnabled(kind)
        item?.isVisible = enabled
        if enabled { tick() }
    }

    /// 低频轮询（CPU 1 次/秒，其余 2 次/秒）：只判断开关和「采样值是否变化」。
    /// 开关仍以共享 plist 为真相源（分布式通知在不同签名的进程间可能被拦截），
    /// 只是从每帧 30 次降到 1–2 次/秒，开关响应最多慢 1 秒。
    private func tick() {
        item?.isVisible = StatusBridge.isEnabled(kind)
        guard let button = item?.button, item?.isVisible == true else { return }
        guard animationTimer == nil else { return }   // 正在过渡，不重复启动
        let actual = metrics.snapshot()
        if let lastDrawn, !Self.changed(actual, lastDrawn, kind: kind) { return }

        // 数值变了：先按实际值画一帧，再启动约 0.3 秒的短过渡（10fps × 3 帧）。
        metrics.beginDisplayAnimation()
        animationFrames = 0
        draw(actual, on: button)
        let timer = Timer(timeInterval: 1.0 / 10, repeats: true) { [weak self] _ in
            self?.animateTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func animateTick() {
        animationFrames += 1
        guard let button = item?.button else { return }
        // 最后一帧直接对齐实际值：0.3 秒插值只能收敛约 86%，静止后不再重绘，
        // 不对齐就会永远停在中间值。
        let s = animationFrames >= 3 ? metrics.settleDisplay() : metrics.displaySnapshot()
        draw(s, on: button)
        if animationFrames >= 3 {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    /// 各指标只看自己那一列；阈值按显示精度取，避免 0.1% 的抖动反复触发动画。
    private static func changed(_ a: SystemMetrics.Snapshot, _ b: SystemMetrics.Snapshot,
                                kind: IndicatorKind) -> Bool {
        switch kind {
        // CPU 空闲时也常在几个百分点间抖动，阈值放宽到 2%，避免无意义的反复过渡。
        case .cpu: return abs(a.cpu - b.cpu) > 0.02
        case .gpu: return abs(a.gpu - b.gpu) > 0.02
        case .ram: return abs(a.memoryUsed - b.memoryUsed) > 0.008
                    || a.memoryPressure != b.memoryPressure
        case .temp: return abs(a.tempMax - b.tempMax) > 0.4
        }
    }

    private func draw(_ s: SystemMetrics.Snapshot, on button: NSStatusBarButton) {
        let image: NSImage
        switch kind {
        case .cpu:
            image = RingIcon.make(label: kind.label, fraction: s.cpu, tail: 0,
                                  color: RingIcon.color(for: s.cpu, warn: 0.6, critical: 0.85),
                                  foreground: RingIcon.foreground(for: button.effectiveAppearance))
        case .gpu:
            image = RingIcon.make(label: kind.label, fraction: s.gpu, tail: 0,
                                  color: RingIcon.color(for: s.gpu, warn: 0.7, critical: 0.9),
                                  foreground: RingIcon.foreground(for: button.effectiveAppearance))
        case .ram:
            image = RingIcon.make(label: kind.label, fraction: s.memoryUsed,
                                  tail: max(0, s.memoryTotal - s.memoryUsed),
                                  color: RingIcon.color(forPressure: s.memoryPressure),
                                  foreground: RingIcon.foreground(for: button.effectiveAppearance))
        case .temp:
            let low = min(1, max(0, s.tempMin / 100))
            let high = min(1, max(0, s.tempMax / 100))
            image = RingIcon.make(label: kind.label, fraction: low, tail: max(0, high - low),
                                  color: RingIcon.color(forTemperature: s.tempMax),
                                  foreground: RingIcon.foreground(for: button.effectiveAppearance))
        }
        button.image = image
        lastDrawn = s
    }

    func applicationWillTerminate(_ notification: Notification) {
        sampleTimer?.invalidate()
        animationTimer?.invalidate()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }
}

/// 覆盖在按钮上的透明视图：左键排行，右键设置。
private final class HelperClickView: NSView {
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onLeftClick?() }
    override func rightMouseDown(with event: NSEvent) { onRightClick?() }
}
