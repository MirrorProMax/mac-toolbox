import AppKit

/// 单个 #07 指标的 helper App 宿主。四个独立进程，各自持有一个 NSStatusItem，
/// 因此 macOS 把它们当四个独立 App 图标——可以各自 ⌘ 拖动排序、各自被系统隐藏。
final class StatusHelperDelegate: NSObject, NSApplicationDelegate {
    private let mainAppBundleID = "com.example.mactoolbox.app"
    private let kind: IndicatorKind
    private let metrics: SystemMetrics
    private var item: NSStatusItem?
    private var timer: Timer?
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

        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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

    private func tick() {
        // 每帧读一次开关（一次 bool 读取极廉价），不依赖跨进程通知是否送达——
        // 分布式通知在不同签名的进程间可能被系统拦截，这里以共享 plist 为真相源。
        item?.isVisible = StatusBridge.isEnabled(kind)
        guard let button = item?.button, item?.isVisible == true else { return }
        let s = metrics.displaySnapshot()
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
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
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
