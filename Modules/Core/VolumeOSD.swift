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

    private init() {}

    /// 由 `NativeLevel.postLevelDidChange` 在音量百分比落定时调用（可在任意队列）。
    func show(percent: Int, displayID: CGDirectDisplayID?) {
        guard Preferences.volumeOSDEnabled else { return }
        let value = min(100, Swift.max(0, percent))
        DispatchQueue.main.async { [self] in
            self.hideWork?.cancel()
            let panel = self.ensurePanel()
            (panel.contentView as? VolumeOSDView)?.percent = value
            panel.contentView?.needsDisplay = true
            self.place(panel, on: displayID)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            self.animateIn(panel)

            let work = DispatchWorkItem { [weak self, weak panel] in
                guard let panel, let self else { return }
                self.animateOut(panel)
            }
            self.hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + self.visibleFor, execute: work)
        }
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
    private func place(_ panel: NSPanel, on displayID: CGDirectDisplayID?) {
        let screen = NSScreen.screens.first { screen in
            guard let id = displayID,
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return false }
            return CGDirectDisplayID(truncating: number) == id
        } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        // visibleFrame 已扣掉菜单栏，顶边即菜单栏下沿；再留 6pt 让胶囊不与菜单栏贴死。
        let x = frame.midX - size.width / 2
        let y = frame.maxY - size.height - 6
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    /// 从顶部略微下移 + 淡入，模拟灵动岛「落下」。
    private func animateIn(_ panel: NSPanel) {
        let final = panel.frame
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

    /// 向上收回 + 淡出。
    private func animateOut(_ panel: NSPanel) {
        let current = panel.frame
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(NSRect(x: current.minX, y: current.minY + 10,
                                             width: current.width, height: current.height),
                                      display: true)
            panel.animator().alphaValue = 0
        }) {
            panel.orderOut(nil)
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

        // 分段音量格（16 段，对齐 macOS 原生 OSD 概念）：已点亮为白，未点亮为半透明白。
        let segments = 16
        let trackX = iconX + iconSize + 12
        let trackRight = bounds.width - 64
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

        // 百分比数字。
        let value = NSString(string: "\(percent)%")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = value.size(withAttributes: attrs)
        value.draw(at: NSPoint(x: bounds.width - 16 - size.width, y: midY - size.height / 2),
                   withAttributes: attrs)
    }
}
