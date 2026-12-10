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

        // 左右键都打开主 App 的 #07 设置面板；透传 tabIndex 让它直接停在对应页签。
        if let button = item.button {
            let view = HelperClickView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.onClick = { [weak self] in
                guard let self else { return }
                // 主 App 正常在跑（helper 就是它拉起的）：只发通知弹 #07 小窗。
                // 不能对已运行的 App 调 launchApplication——那会触发
                // applicationShouldHandleReopen，额外弹一次「Mac 工具箱设置」大窗。
                if NSRunningApplication.runningApplications(
                    withBundleIdentifier: self.mainAppBundleID).isEmpty {
                    // 异常兜底：主 App 崩溃留下孤儿 helper 时才拉起，等它注册通知后再发。
                    NSWorkspace.shared.launchApplication(
                        withBundleIdentifier: self.mainAppBundleID,
                        options: [], additionalEventParamDescriptor: nil, launchIdentifier: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        self?.postOpenSettings()
                    }
                } else {
                    self.postOpenSettings()
                }
            }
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

/// 覆盖在按钮上的透明视图：左右键都转发为同一个点击（打开设置）。
private final class HelperClickView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
}
