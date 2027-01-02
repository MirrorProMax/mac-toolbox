import AppKit

/// 音量 / 亮度 OSD 的共享外壳：面板管理、滑入淡出、连发续期、分段格与百分比绘制。
/// 两个具体子类各自保留独立实例与开关，触发时机也各自不变。
class LevelOSD {
    let kind: OSDKind
    var isEnabled: Bool { true }
    func drawIcon(iconX: CGFloat, midY: CGFloat) {}

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private let visibleFor: TimeInterval = 1.4
    /// 浮层当前是否在屏幕上（含淡出动画期间）。连续调节时据此跳过入场动画。
    private var isVisible = false
    /// 每次 show 自增，用来作废上一次淡出的 completion，避免淡出中途被新按键误关。
    private var generation: UInt64 = 0

    init(kind: OSDKind) { self.kind = kind }

    /// 可在任意队列调用：连发时每 50~140ms 一次，只有首次显示才播入场动画，之后就地刷新并续期。
    func show(percent: Int, displayID: CGDirectDisplayID?) {
        guard isEnabled else { return }
        let value = min(100, Swift.max(0, percent))
        DispatchQueue.main.async { [self] in
            // 互斥：后来者立即收起另一方，避免两个胶囊互相遮挡。
            OSDCoordinator.shared.claim(kind)
            self.hideWork?.cancel()
            self.generation &+= 1
            let gen = self.generation
            let panel = self.ensurePanel()
            (panel.contentView as? LevelOSDView)?.percent = value
            panel.contentView?.needsDisplay = true
            let final = self.finalFrame(on: displayID)

            if self.isVisible {
                // 已在屏幕上：只把可能正在进行的淡出覆盖回「满不透明 + 最终位置」，
                // 绝不重播入场动画。位置本来就在 final，setFrame 是 no-op，不会闪。
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().setFrame(final, display: true)
                    panel.animator().alphaValue = 1
                }
            } else {
                self.isVisible = true
                panel.setFrame(final, display: false)
                panel.alphaValue = 1
                panel.orderFrontRegardless()
                self.animateIn(panel, final: final)
            }

            let work = DispatchWorkItem { [weak self, weak panel] in
                guard let panel, let self else { return }
                self.animateOut(panel, gen: gen)
            }
            self.hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + self.visibleFor, execute: work)
        }
    }

    /// 被另一个 OSD 抢占时立即收起。不经过淡出动画，也不反向通知协调器，避免来回互踢。
    func dismiss() {
        dispatchPrecondition(condition: .onQueue(.main))
        hideWork?.cancel()
        generation &+= 1
        guard isVisible else { return }
        panel?.orderOut(nil)
        isVisible = false
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = NSSize(width: 300, height: 62)
        let panel = OSDPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = LevelOSDView(kind: kind, frame: NSRect(origin: .zero, size: size))
        self.panel = panel
        return panel
    }

    /// 浮层显示在目标屏幕顶部正中；找不到对应屏幕时回落到主屏。
    private func finalFrame(on displayID: CGDirectDisplayID?) -> NSRect {
        let screen = NSScreen.screens.first { screen in
            guard let id = displayID,
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDirectDisplayID(truncating: number) == id
        } ?? NSScreen.main ?? NSScreen.screens.first
        let size = NSSize(width: 300, height: 62)
        guard let screen else {
            return NSRect(x: 0, y: 0, width: size.width, height: size.height)
        }
        let frame = screen.visibleFrame
        // visibleFrame 已扣掉菜单栏，顶边即菜单栏下沿；再留 6pt 让胶囊不与菜单栏贴死。
        let x = frame.midX - size.width / 2
        let y = frame.maxY - size.height - 6
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// 从顶部略微下移 + 淡入，模拟灵动岛「落下」。仅首次显示调用。
    private func animateIn(_ panel: NSPanel, final: NSRect) {
        panel.setFrame(NSRect(x: final.minX, y: final.minY + 14,
                              width: final.width, height: final.height), display: false)
        panel.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(final, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// 向上收回 + 淡出。completion 用 generation 守卫：淡出期间若又有按键（generation
    /// 已变），那一轮 show 会重新显示并续期，这里就不能再把面板关掉。
    private func animateOut(_ panel: NSPanel, gen: UInt64) {
        let current = panel.frame
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(NSRect(x: current.minX, y: current.minY + 10,
                                             width: current.width, height: current.height),
                                      display: true)
            panel.animator().alphaValue = 0
        }) { [weak self] in
            guard let self, self.generation == gen else { return }
            panel.orderOut(nil)
            self.isVisible = false
            OSDCoordinator.shared.release(self.kind)
        }
    }
}

/// 不抢焦点、不进 Cmd+Tab 的浮层面板。
private final class OSDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 灵动岛风格：深色胶囊 + 图标 + 16 段进度格 + 百分比。
private final class LevelOSDView: NSView {
    let kind: OSDKind
    var percent: Int = 0

    init(kind: OSDKind, frame: NSRect) {
        self.kind = kind
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds
        let radius = bounds.height / 2
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                                      xRadius: radius, yRadius: radius)
        NSColor.black.withAlphaComponent(0.9).setFill()
        background.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        background.lineWidth = 1
        background.stroke()

        let midY = bounds.midY
        let iconX: CGFloat = 20
        let iconSize: CGFloat = 22
        switch kind {
        case .volume:
            VolumeOSD.shared.drawIcon(iconX: iconX, midY: midY)
        case .brightness:
            BrightnessOSD.shared.drawIcon(iconX: iconX, midY: midY)
        }

        // 百分比数字右对齐到胶囊右侧固定边距。先按「最宽文本 100%」反推进度条右端，
        // 保证位数最多时也留出固定间距；进度条右端固定，不随百分比位数跳变。
        let value = NSString(string: "\(percent)%")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = value.size(withAttributes: attrs)
        let numberRight = bounds.width - 16
        let numberGap: CGFloat = 16
        let widestNumber = NSString(string: "100%").size(withAttributes: attrs).width

        // 分段进度格（16 段，对齐 macOS 原生 OSD 概念）：已点亮为白，未点亮为半透明白。
        let segments = 16
        let trackX = iconX + iconSize + 12
        let trackRight = numberRight - widestNumber - numberGap
        let trackWidth = trackRight - trackX
        let gap: CGFloat = 3
        let segWidth = (trackWidth - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let lit = Int(round(Double(percent) / 100.0 * Double(segments)))
        let segH: CGFloat = 10
        for i in 0..<segments {
            let x = trackX + CGFloat(i) * (segWidth + gap)
            let rect = NSRect(x: x, y: midY - segH / 2, width: segWidth, height: segH)
            let color = i < lit ? NSColor.white.withAlphaComponent(0.95)
                                : NSColor.white.withAlphaComponent(0.18)
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }

        // 数字画在最上层，右边缘对齐 numberRight。
        value.draw(at: NSPoint(x: numberRight - size.width, y: midY - size.height / 2),
                   withAttributes: attrs)
    }
}
