import AppKit

/// #07 的菜单栏圆环图标：18pt 见方的圆环 + 环中间一行窄体标签（CPU / GPU / RAM）。
///
/// 圆环长度 = 占用率，颜色 = 压力等级。内存多画一段「B 到 C 的差值」，
/// 用前景色区分「已用」与「可回收边缘」。
///
/// 前景色必须显式传入：菜单栏在系统浅色模式下可能因深色壁纸自动变暗，
/// 此时 `labelColor` 仍按浅色解析成黑色，黑字画在深色菜单栏上会隐形。
enum RingIcon {
    static let size = NSSize(width: 18, height: 18)

    /// 按菜单栏按钮的实际外观取前景色（黑 / 白）。
    static func foreground(for appearance: NSAppearance?) -> NSColor {
        let resolved = appearance ?? NSApp.effectiveAppearance
        return resolved.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    }

    /// - Parameters:
    ///   - fraction: 主弧长度 0...1（占用率）。
    ///   - tail: 尾段长度 0...1（内存 B→C 差值），主弧之后用前景色画。
    ///   - color: 主弧颜色（按压力等级）。
    ///   - foreground: 轨道与文字的底色（黑 / 白，由菜单栏外观决定）。
    static func make(label: String, fraction: Double, tail: Double,
                     color: NSColor, foreground: NSColor) -> NSImage {
        let scale: CGFloat = 2
        let pixelsWide = Int(size.width * scale)
        let pixelsHigh = Int(size.height * scale)

        let image = NSImage(size: size)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return image }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let center = NSPoint(x: size.width / 2, y: size.height / 2)
        let radius: CGFloat = 7.5
        let lineWidth: CGFloat = 2
        let startAngle: CGFloat = 90

        // 轨道底圈：始终画满，表示 100% 的刻度。
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        foreground.withAlphaComponent(0.22).setStroke()
        track.stroke()

        let main = min(1, max(0, fraction))
        if main > 0.002 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius,
                          startAngle: startAngle, endAngle: startAngle - 360 * main,
                          clockwise: true)
            arc.lineWidth = lineWidth
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
        }

        // 尾段：接着主弧往后画，长度 = min(剩余空间, tail)。
        let tailLength = min(1 - main, max(0, tail))
        if tailLength > 0.002 {
            let from = startAngle - 360 * main
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius,
                          startAngle: from, endAngle: from - 360 * tailLength,
                          clockwise: true)
            arc.lineWidth = lineWidth
            foreground.setStroke()
            arc.stroke()
        }

        // 环中间的标签。窄体 6pt：实测 "RAM" 仅 10.1pt 宽，13pt 内圆放得下。
        let font = NSFont.systemFont(ofSize: 6, weight: .semibold, width: .compressed)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foreground,
        ]
        let text = NSAttributedString(string: label, attributes: attributes)
        let textSize = text.size()
        text.draw(at: NSPoint(x: center.x - textSize.width / 2,
                              y: center.y - textSize.height / 2))

        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    /// #07-4 温度叠加环：每个测温点都从 12 点起点画自己的弧，弧长 = 该点绝对温度
    /// （0–100°C 量程），高温弧长、低温弧短；所有弧叠在一起，**温度降序绘制**——
    /// 最高温先画在底层、最低温最后画在顶层，短弧盖在长弧上，各层都露得出来。
    /// 颜色只按温度排名取：最高温红 → 中位白 → 最低温绿，红白绿渐变按点数均分，
    /// 与绝对温度无关（用户 2026-12-11 定）。
    ///
    /// - temps: 各测温点摄氏度（传感器顺序），≤0 的无效读数会被剔除。
    /// - foreground: 轨道与标签底色（黑 / 白，由菜单栏外观决定）。
    static func makeTemperatureArcs(label: String, temps: [Double],
                                    foreground: NSColor) -> NSImage {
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

        let center = NSPoint(x: size.width / 2, y: size.height / 2)
        let radius: CGFloat = 7.5
        let lineWidth: CGFloat = 2
        let startAngle: CGFloat = 90

        // 轨道底圈：始终画满，表示 100% 的刻度。
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = lineWidth
        foreground.withAlphaComponent(0.22).setStroke()
        track.stroke()

        let valid = temps.filter { $0 > 0 }.sorted(by: >)   // 降序：最高温先画在底层
        let count = valid.count
        if count > 0 {
            for (index, temp) in valid.enumerated() {
                let fraction = min(1, max(0, temp / 100))
                let sweep = 360 * fraction
                if sweep < 0.01 { continue }
                // 颜色按排名：index 0（最高温）= 红，末位（最低温）= 绿，中间白。
                let ratio = count > 1 ? Double(index) / Double(count - 1) : 0
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius,
                              startAngle: startAngle, endAngle: startAngle - sweep, clockwise: true)
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .butt
                Self.rankColor(ratio).setStroke()
                arc.stroke()
            }
        }

        // 环中间的标签，与普通圆环一致。
        let font = NSFont.systemFont(ofSize: 6, weight: .semibold, width: .compressed)
        let text = NSAttributedString(string: label, attributes: [
            .font: font,
            .foregroundColor: foreground,
        ])
        let textSize = text.size()
        text.draw(at: NSPoint(x: center.x - textSize.width / 2,
                              y: center.y - textSize.height / 2))

        image.addRepresentation(rep)
        image.isTemplate = false
        return image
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

    /// #07-4 叠加环的排名色标：ratio=0（最高温）红、0.5 白、1（最低温）绿，中间线性插值。
    /// 只取决于测温点在排序中的相对位置，与绝对温度无关。
    static func rankColor(_ ratio: Double) -> NSColor {
        let red = NSColor.systemRed.usingColorSpace(.deviceRGB) ?? .systemRed
        let white = NSColor.white.usingColorSpace(.deviceRGB) ?? .white
        let green = NSColor.systemGreen.usingColorSpace(.deviceRGB) ?? .systemGreen
        func mix(_ a: NSColor, _ b: NSColor, _ t: Double) -> NSColor {
            NSColor(deviceRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                    green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                    blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t,
                    alpha: 1)
        }
        let r = min(1, max(0, ratio))
        if r <= 0.5 { return mix(red, white, r * 2) }
        return mix(white, green, (r - 0.5) * 2)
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
