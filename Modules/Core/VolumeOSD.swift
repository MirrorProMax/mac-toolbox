import AppKit

/// #02-2 音量 OSD：音量落定后在目标显示器顶部正中短暂显示「灵动岛」风格浮层。
///
/// 工具箱吞掉音量键事件并直写 DDC，macOS 原生音量提示不会出现（而且它显示的是
/// 系统输出音量，不是显示器音量），所以这里自己画一个显示真实 DDC 百分比的浮层。
/// 设计参考（2026-12-08）：MewNotch / boring.notch / Ledge 的 notch HUD——深色胶囊、
/// 屏幕顶部正中贴边、喇叭图标 + 分段音量格 + 百分比、出现时从顶部滑入、停留后淡出。
/// 开关走 `Preferences.volumeOSDEnabled`，默认开启；每次显示时现读，改设置立即生效。
final class VolumeOSD {
    static let shared = VolumeOSD()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private let visibleFor: TimeInterval = 1.4
    /// 浮层当前是否在屏幕上（含淡出动画期间）。连续调节时据此跳过入场动画。
    private var isVisible = false
    /// 每次 show 自增，用来作废上一次淡出的 completion，避免淡出中途被新按键误关。
    private var generation: UInt64 = 0

    private init() {}

    /// 由 `NativeLevel.postLevelDidChange` 在音量百分比落定时调用（可在任意队列）。
    /// 音量是瞬时写入，连发时每 50~140ms 就会调一次：**只有首次显示才播放入场动画**，
    /// 之后就地刷新数字并续期。若每次都重播 0.22s 的滑入淡入，会被更快的连发反复
    /// 拽回起点，视觉上就是剧烈闪烁。
    func show(percent: Int, displayID: CGDirectDisplayID?) {
        guard Preferences.volumeOSDEnabled else { return }
        let value = min(100, Swift.max(0, percent))
        DispatchQueue.main.async { [self] in
            // 音量 / 亮度 OSD 互斥：后来者立即收起另一方，避免两个胶囊互相遮挡。
            OSDCoordinator.shared.claim(.volume)
            self.hideWork?.cancel()
            self.generation &+= 1
            let gen = self.generation
            let panel = self.ensurePanel()
            (panel.contentView as? VolumeOSDView)?.percent = value
            panel.contentView?.needsDisplay = true
            let final = self.finalFrame(on: displayID)

            if self.isVisible {
                // 已在屏幕上：只把可能正在进行的淡出动画覆盖回「满不透明 + 最终位置」，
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
    /// 私有方法只在主线程被调用（由 OSDCoordinator 的 claim 派发）。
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
        panel.contentView = VolumeOSDView(frame: NSRect(origin: .zero, size: size))
        self.panel = panel
        return panel
    }

    /// 浮层显示在音量真正被改动的那台屏幕顶部正中；找不到对应屏幕时回落到主屏。
    /// 只算目标帧、不直接设置——首次显示与连续更新都要用同一个 final。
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
            OSDCoordinator.shared.release(.volume)
        }
    }
}

/// 不抢焦点、不进 Cmd+Tab 的浮层面板。
private final class OSDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 灵动岛风格：深色胶囊 + 喇叭图标 + 分段音量格 + 百分比。
private final class VolumeOSDView: NSView {
    var percent: Int = 0

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds
        // 胶囊底：接近纯黑、大圆角（高度一半），细的浅色描边。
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

        // 手绘喇叭：SF Symbol 模板图在深色底上会被画成黑色，对比度不够。
        let speaker = NSBezierPath()
        speaker.move(to: NSPoint(x: iconX, y: midY - 4))
        speaker.line(to: NSPoint(x: iconX + 4, y: midY - 4))
        speaker.line(to: NSPoint(x: iconX + 10, y: midY - 10))
        speaker.line(to: NSPoint(x: iconX + 10, y: midY + 10))
        speaker.line(to: NSPoint(x: iconX + 4, y: midY + 4))
        speaker.line(to: NSPoint(x: iconX, y: midY + 4))
        speaker.close()
        NSColor.white.withAlphaComponent(0.95).setFill()
        speaker.fill()
        for r in [CGFloat(4), CGFloat(8)] {
            let wave = NSBezierPath()
            wave.appendArc(withCenter: NSPoint(x: iconX + 10, y: midY), radius: r,
                           startAngle: -38, endAngle: 38)
            wave.lineWidth = 1.6
            NSColor.white.withAlphaComponent(0.9).setStroke()
            wave.stroke()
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

        // 分段音量格（16 段，对齐 macOS 原生 OSD 概念）：已点亮为白，未点亮为半透明白。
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
