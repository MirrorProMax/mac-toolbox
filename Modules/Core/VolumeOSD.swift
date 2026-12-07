import AppKit

/// #02-2 音量 OSD：音量落定后在目标显示器上短暂显示百分比浮层。
///
/// 工具箱吞掉音量键事件并直写 DDC，macOS 原生音量提示不会出现（而且它显示的是
/// 系统输出音量，不是显示器音量），所以这里自己画一个显示真实 DDC 百分比的浮层。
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

            let work = DispatchWorkItem { [weak self, weak panel] in
                panel?.orderOut(nil)
                self?.hideWork = nil
            }
            self.hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + self.visibleFor, execute: work)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = NSSize(width: 268, height: 104)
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

    /// 浮层显示在音量真正被改动的那台屏幕上；找不到对应屏幕时回落到主屏。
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
        panel.setFrame(NSRect(x: frame.midX - size.width / 2,
                              y: frame.midY - size.height / 2 + 80,
                              width: size.width, height: size.height),
                       display: true)
    }
}

/// 不抢焦点、不进 Cmd+Tab 的浮层面板。
private final class OSDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class VolumeOSDView: NSView {
    var percent: Int = 0

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 18, yRadius: 18)
        NSColor.black.withAlphaComponent(0.78).setFill()
        background.fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        background.lineWidth = 1
        background.stroke()

        // 手绘喇叭：SF Symbol 模板图在深色底上会被画成黑色，对比度不够。
        let speaker = NSBezierPath()
        speaker.move(to: NSPoint(x: 20, y: 67))
        speaker.line(to: NSPoint(x: 24, y: 67))
        speaker.line(to: NSPoint(x: 30, y: 61))
        speaker.line(to: NSPoint(x: 30, y: 81))
        speaker.line(to: NSPoint(x: 24, y: 75))
        speaker.line(to: NSPoint(x: 20, y: 75))
        speaker.close()
        NSColor.white.withAlphaComponent(0.92).setFill()
        speaker.fill()
        for radius in [CGFloat(4), CGFloat(8)] {
            let wave = NSBezierPath()
            wave.appendArc(withCenter: NSPoint(x: 30, y: 71), radius: radius,
                           startAngle: -40, endAngle: 40)
            wave.lineWidth = 1.6
            NSColor.white.withAlphaComponent(0.9).setStroke()
            wave.stroke()
        }

        let label = NSString(string: "音量")
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75),
        ]
        label.draw(at: NSPoint(x: 52, y: bounds.height - 42), withAttributes: labelAttrs)

        let value = NSString(string: "\(percent)%")
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let valueSize = value.size(withAttributes: valueAttrs)
        value.draw(at: NSPoint(x: bounds.width - 20 - valueSize.width,
                               y: bounds.height - 54),
                   withAttributes: valueAttrs)

        let track = NSRect(x: 20, y: 24, width: bounds.width - 40, height: 8)
        NSColor.white.withAlphaComponent(0.2).setFill()
        NSBezierPath(roundedRect: track, xRadius: 4, yRadius: 4).fill()
        if percent > 0 {
            let width = track.width * CGFloat(percent) / 100
            let filled = NSRect(x: track.minX, y: track.minY, width: width, height: track.height)
            let radius = min(4, width / 2)
            NSColor.white.withAlphaComponent(0.92).setFill()
            NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
        }
    }
}
