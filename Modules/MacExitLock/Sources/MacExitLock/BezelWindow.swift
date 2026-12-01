import AppKit

/// 屏幕中央的进度提示窗。无边框、置顶、不抢焦点。
/// 显示 Cmd+Q 长按倒计时进度,松手即消失。
final class BezelWindowController: NSObject {
    private var window: NSWindow!
    private var containerView: NSView!
    private var progressLayer: CALayer!
    private var trackLayer: CALayer!
    private var titleLabel: NSTextField!

    private let size = NSSize(width: 240, height: 90)

    /// 诊断探针(DIAG):列出当前 App 全部窗口的真实状态,用于排查
    /// 「切屏/全屏后其它 App 内控件点不了」。重点看 bezel 是否残留在屏幕上。
    /// 只读,不改变任何状态;生产环境可保留(开销极低,仅被调用时执行)。
    func diagnosticWindowStates() -> String {
        let wins = NSApp.windows
        if wins.isEmpty { return "无窗口" }
        return wins.map { w in
            let vis = w.isVisible ? "可见" : "隐藏"
            let lvl = Int(w.level.rawValue)
            let ignores = w.ignoresMouseEvents ? "穿透" : "吃鼠标"
            let frame = String(format: "%.0f,%.0f %.0fx%.0f",
                               w.frame.origin.x, w.frame.origin.y,
                               w.frame.width, w.frame.height)
            return "[\(vis) level=\(lvl) \(ignores) \(frame)]"
        }.joined(separator: " ")
    }

    override init() {
        super.init()
        setupWindow()
    }

    /// 显示器参数变化时的轻量适配:只把现有窗口重新定位到当前屏幕中央,
    /// **不销毁重建 NSWindow**。窗口对象稳定,避免重建瞬间层级/Space 扰动干扰其它 App。
    func adaptToScreenChange() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.adaptToScreenChange() }
            return
        }
        guard window != nil else { return }
        repositionToActiveScreen()
        DiagnosticLog.log("[DIAG] bezel 轻量重定位(未重建): \(diagnosticWindowStates())")
    }

    /// 会话切换 / 显示器变化后重建窗口。
    /// 旧 `NSWindow` 绑定在「创建它的登录会话」及其屏幕几何上,切到另一个会话后
    /// 在当前会话屏幕上根本无法渲染 —— 因此必须丢弃旧窗口,在当前会话/屏幕下重新创建。
    /// 保留本 controller 对象不变,`EventMonitor` 持有的 weak 引用仍然有效。
    func rebuild() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.rebuild() }
            return
        }
        // DIAG:重建前先记录窗口真实状态(切屏/全屏时 bug 触发点)
        DiagnosticLog.log("[DIAG] bezel rebuild 前窗口状态: \(diagnosticWindowStates())")
        window?.orderOut(nil)
        // 引用置 nil 后,旧 NSWindow 连同其 CALayer / 子视图一并释放。
        window = nil
        containerView = nil
        progressLayer = nil
        trackLayer = nil
        titleLabel = nil
        setupWindow()
        DiagnosticLog.log("[DIAG] bezel rebuild 后窗口状态: \(diagnosticWindowStates())")
        DiagnosticLog.log("bezel 窗口已重建(适配当前会话/屏幕)")
    }

    private func setupWindow() {
        // NSScreen.main 在会话切换/显示器热插拔的瞬时可能为 nil,回退到第一块屏幕,
        // 避免提前 return 导致 trackLayer / progressLayer 停留在 nil(后续 updateProgress 会崩)。
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let center = NSPoint(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.midY - size.height / 2
        )
        let rect = NSRect(origin: center, size: size)

        window = NSWindow(
            contentRect: rect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.hasShadow = true
        window.ignoresMouseEvents = true
        // 移除 .canJoinAllSpaces / .fullScreenAuxiliary:
        // 这两个属性会让这个浮层窗口附着到所有桌面 Space 并盖在全屏窗口之上。
        // 切全屏/断多屏时,即使窗口隐藏,Electron 应用(WorkBuddy/企微)的 hit-test
        // 仍可能被这个跨 Space 的 floating 窗口干扰 —— 表现为窗口内控件点不了。
        // bezel 只在长按 ⌘Q 的瞬间需要可见,无需跨 Space,故去掉。
        window.isReleasedWhenClosed = false

        // 容器视图:圆角半透明背景
        containerView = NSView(frame: NSRect(origin: .zero, size: size))
        containerView.wantsLayer = true
        containerView.layer?.cornerRadius = 16
        containerView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        containerView.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        containerView.layer?.borderWidth = 1

        // 标题文字
        titleLabel = NSTextField(labelWithString: "⌘Q 长按中…松手取消")
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(titleLabel)

        // 进度轨道背景
        let trackHeight: CGFloat = 6
        let trackInset: CGFloat = 24
        let trackRect = NSRect(
            x: trackInset,
            y: 18,
            width: size.width - trackInset * 2,
            height: trackHeight
        )
        trackLayer = CALayer()
        trackLayer.frame = trackRect
        trackLayer.cornerRadius = trackHeight / 2
        trackLayer.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        containerView.layer?.addSublayer(trackLayer)

        // 进度填充
        progressLayer = CALayer()
        progressLayer.frame = NSRect(x: trackRect.origin.x, y: trackRect.origin.y, width: 0, height: trackRect.height)
        progressLayer.cornerRadius = trackHeight / 2
        progressLayer.backgroundColor = NSColor.systemBlue.cgColor
        containerView.layer?.addSublayer(progressLayer)

        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            titleLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 16),
            titleLabel.widthAnchor.constraint(equalToConstant: size.width - 32)
        ])

        window.contentView = containerView
    }

    /// 显示 bezel 并重置进度,同时把窗口定位到当前正在使用的屏幕中央
    func show() {
        // NSWindow/CALayer 操作必须在主线程。show() 经 beginArmingIfNeeded 已在 main 调用,
        // 这里再做一次保险,避免在异常调用路径下跨线程触碰窗口。
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.show() }
            return
        }
        guard let window = window, let progressLayer = progressLayer else { return }
        repositionToActiveScreen()
        // 归零必须禁用隐式动画:否则 Core Animation 会用默认 0.25s 把宽度从"上次的残留值"
        // 平滑收缩到 0,而窗口此刻正好 orderFront 显示出来,肉眼看到"进度条先出现在旧位置再缩到 0",
        // 表现为"松手再按不是从 0 开始"。与 updateProgress 保持一致,用事务关掉动画。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        progressLayer.frame.size.width = 0
        CATransaction.commit()
        window.orderFrontRegardless()
    }

    /// 根据鼠标所在屏幕(即当前使用屏幕)重新计算居中位置。
    /// 窗口只改位置、不重建:用 setFrameOrigin 把窗口原点设到目标屏幕中央。
    /// 取不到鼠标所在屏时,回退主屏,再回退第一块屏。
    private func repositionToActiveScreen() {
        guard let window = window else { return }
        let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen = activeScreen else { return }
        let origin = NSPoint(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.midY - size.height / 2
        )
        window.setFrameOrigin(origin)
    }

    /// 隐藏 bezel
    func hide() {
        window?.orderOut(nil)
    }

    /// 0.0 ~ 1.0
    func updateProgress(_ progress: Double) {
        // 防御:若 setupWindow() 曾因取不到屏幕而提前返回,layer 可能为 nil。
        // CALayer 是引用类型,guard 遮蔽后的局部名仍指向同一对象,写 frame 生效。
        guard let trackLayer = trackLayer, let progressLayer = progressLayer else { return }
        let totalWidth = trackLayer.frame.width
        let clamped = min(1.0, max(0.0, progress))
        CATransaction.begin()
        CATransaction.setDisableActions(true) // 不要动画,跟随定时器实时刷新
        progressLayer.frame.size.width = totalWidth * CGFloat(clamped)
        CATransaction.commit()
    }
}