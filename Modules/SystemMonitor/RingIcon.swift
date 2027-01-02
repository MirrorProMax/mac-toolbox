import AppKit

/// #07 的菜单栏圆环图标：18pt 见方的圆环 + 环中间一行窄体标签（CPU / GPU / RAM / TMP）。
///
/// 前景色必须显式传入：菜单栏在系统浅色模式下可能因深色壁纸自动变暗，
/// 此时 `labelColor` 仍按浅色解析成黑色，黑字画在深色菜单栏上会隐形。
enum RingIcon {
    static let size = NSSize(width: 18, height: 18)
    private static let center = NSPoint(x: size.width / 2, y: size.height / 2)
    private static let radius: CGFloat = 7.5
    private static let lineWidth: CGFloat = 2
    private static let startAngle: CGFloat = 90

    /// 按菜单栏按钮的实际外观取前景色（黑 / 白）。
    static func foreground(for appearance: NSAppearance?) -> NSColor {
        let resolved = appearance ?? NSApp.effectiveAppearance
        return resolved.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    }

    /// 通用圆环画布：轨道底圈（前景色 22%）→ 调用方画弧 → 中央窄体标签。
    private static func render(label: String, foreground: NSColor,
                               arcs: () -> Void) -> NSImage {
        let scale: CGFloat = 2
        let image = NSImage(size: size)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size.width * scale),
                                         pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return image }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        foreground.withAlphaComponent(0.22).setStroke()
        track.stroke()

        arcs()

        // 窄体 6pt：实测 "RAM" 仅 10.1pt 宽，13pt 内圆放得下。
        let text = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 6, weight: .semibold, width: .compressed),
            .foregroundColor: foreground,
        ])
        let textSize = text.size()
        text.draw(at: NSPoint(x: center.x - textSize.width / 2,
                              y: center.y - textSize.height / 2))

        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    /// 顺时针画一段弧。fraction 0...1 映射为 0...360°；起始角为 12 点方向。
    private static func strokeArc(from start: CGFloat, fraction: Double,
                                  color: NSColor, cap: NSBezierPath.LineCapStyle) {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius,
                      startAngle: start, endAngle: start - 360 * CGFloat(fraction),
                      clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = cap
        color.setStroke()
        arc.stroke()
    }

    /// - fraction: 主弧长度 0...1（占用率）。
    /// - tail: 尾段长度 0...1（内存 B→C 差值），主弧之后用前景色画。
    /// - color: 主弧颜色（按压力等级）。
    /// - foreground: 轨道、尾段与文字的底色（黑 / 白，由菜单栏外观决定）。
    static func make(label: String, fraction: Double, tail: Double,
                     color: NSColor, foreground: NSColor) -> NSImage {
        render(label: label, foreground: foreground) {
            let main = min(1, max(0, fraction))
            if main > 0.002 {
                strokeArc(from: startAngle, fraction: main, color: color, cap: .round)
            }
            // 尾段：接着主弧往后画，长度 = min(剩余空间, tail)。
            let tailLength = min(1 - main, max(0, tail))
            if tailLength > 0.002 {
                strokeArc(from: startAngle - 360 * CGFloat(main),
                          fraction: tailLength, color: foreground, cap: .butt)
            }
        }
    }

    /// #07-4 温度双环（E 方案增强）：
    /// 底层「最高温环」= 最高温 / 100，用前景色画在 z 轴下一层；
    /// 上层彩色环 = 平均温度压力率。上层短、底层长，底层尾部露出即「峰值超出平均」。
    static func makeTemperatureWithPeak(label: String, pressure: Double, peak: Double,
                                        color: NSColor, foreground: NSColor) -> NSImage {
        render(label: label, foreground: foreground) {
            let peakFraction = min(1, max(0, peak))
            if peakFraction > 0.002 {
                strokeArc(from: startAngle, fraction: peakFraction,
                          color: foreground, cap: .round)
            }
            let meanFraction = min(1, max(0, pressure))
            if meanFraction > 0.002 {
                strokeArc(from: startAngle, fraction: meanFraction, color: color, cap: .round)
            }
        }
    }

    /// #07-4 温度叠加环（回退方案，当前未调用）：每个测温点从 12 点画自己的弧，
    /// 弧长 = 绝对温度 / 100，按温度降序绘制，颜色按排名取橙→白渐变。
    static func makeTemperatureArcs(label: String, temps: [Double],
                                    foreground: NSColor) -> NSImage {
        render(label: label, foreground: foreground) {
            let valid = temps.filter { $0 > 0 }.sorted(by: >)
            let count = valid.count
            if count > 0 {
                for (index, temp) in valid.enumerated() {
                    let fraction = min(1, max(0, temp / 100))
                    if fraction * 360 < 0.01 { continue }
                    let ratio = count > 1 ? Double(index) / Double(count - 1) : 0
                    strokeArc(from: startAngle, fraction: fraction,
                              color: rankColor(ratio), cap: .butt)
                }
            }
        }
    }

    /// 百分比类指标：< warn 绿、< critical 橙、否则红。
    static func color(for value: Double, warn: Double, critical: Double) -> NSColor {
        if value >= critical { return .systemRed }
        if value >= warn { return .systemOrange }
        return .systemGreen
    }

    /// 温度按绝对摄氏度着色：< 60 绿、< 80 橙、否则红（用户拍板阈值）。
    static func color(forTemperature celsius: Double) -> NSColor {
        if celsius >= 80 { return .systemRed }
        if celsius >= 60 { return .systemOrange }
        return .systemGreen
    }

    /// #07-4 叠加环的排名色标（两色）：ratio=0（最高温）橙 → 1（最低温）白，线性插值。
    static func rankColor(_ ratio: Double) -> NSColor {
        let orange = NSColor.systemOrange.usingColorSpace(.deviceRGB) ?? .systemOrange
        let white = NSColor.white.usingColorSpace(.deviceRGB) ?? .white
        let r = min(1, max(0, ratio))
        return NSColor(deviceRed: orange.redComponent + (white.redComponent - orange.redComponent) * r,
                       green: orange.greenComponent + (white.greenComponent - orange.greenComponent) * r,
                       blue: orange.blueComponent + (white.blueComponent - orange.blueComponent) * r,
                       alpha: 1)
    }

    /// 内存按系统压力等级着色（1 正常 / 2 警告 / 4 严重）。
    static func color(forPressure level: Int) -> NSColor {
        switch level {
        case 4...: return .systemRed
        case 2...: return .systemOrange
        default: return .systemGreen
        }
    }
}
