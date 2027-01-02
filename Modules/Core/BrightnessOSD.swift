import AppKit

/// #02-1 亮度 OSD：亮度目标值改变后在目标显示器顶部正中短暂显示「灵动岛」风格浮层。
/// 开关走 `Preferences.brightnessOSDEnabled`，每次显示时现读。
/// 触发时机与音量 OSD 不同：亮度默认走平滑追赶，落定触发会让按住键全程 OSD 不刷新，
/// 因此由 `NativeLevel.writeValue` 在**目标值设定时**触发，显示目标百分比。
final class BrightnessOSD: LevelOSD {
    static let shared = BrightnessOSD()

    override var isEnabled: Bool { Preferences.brightnessOSDEnabled }

    private init() { super.init(kind: .brightness) }

    override func drawIcon(iconX: CGFloat, midY: CGFloat) {
        // 手绘太阳：中心圆 + 8 条放射光线（SF Symbol 模板图在深色底上对比度不够）。
        let cx = iconX + 10
        let discR: CGFloat = 4.5
        NSColor.white.withAlphaComponent(0.95).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - discR, y: midY - discR,
                                    width: discR * 2, height: discR * 2)).fill()
        let rayInner: CGFloat = 7
        let rayOuter: CGFloat = 10.5
        for i in 0..<8 {
            let angle = Double(i) * .pi / 4
            let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
            let ray = NSBezierPath()
            ray.move(to: NSPoint(x: cx + dx * rayInner, y: midY + dy * rayInner))
            ray.line(to: NSPoint(x: cx + dx * rayOuter, y: midY + dy * rayOuter))
            ray.lineWidth = 1.8
            ray.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.9).setStroke()
            ray.stroke()
        }
    }
}
