import AppKit

/// #02-2 音量 OSD：音量落定后在目标显示器顶部正中短暂显示「灵动岛」风格浮层。
/// 工具箱吞掉音量键并直写 DDC，原生 OSD 显示的是系统输出音量而非显示器音量，故自绘真实 DDC 百分比。
/// 开关走 `Preferences.volumeOSDEnabled`，每次显示时现读。
final class VolumeOSD: LevelOSD {
    static let shared = VolumeOSD()

    override var isEnabled: Bool { Preferences.volumeOSDEnabled }

    private init() { super.init(kind: .volume) }

    override func drawIcon(iconX: CGFloat, midY: CGFloat) {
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
    }
}
