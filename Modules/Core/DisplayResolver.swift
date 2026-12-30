import Foundation
import AppKit
import CoreGraphics

/// 光标所在显示器解析：按键触发时按当前鼠标位置决定控制哪台显示器。
enum DisplayResolver {
    /// 左右边缘判定宽度：光标落在显示器左右边缘 1pt 内视为「不在屏幕上」。
    ///
    /// 背景（2026-12-07 实测）：连续互通（UC）光标移到 iPad 后，macOS 把本机虚拟光标
    /// **冻结在跨出的那条边上**（x=1919.98，屏宽 1920），坐标不出界、不跟随 iPad 上的
    /// 移动——按坐标判断会永远命中本机显示器，亮度键全部错误落过去。
    /// 左右各留 1pt 即可把这种钉边形态排除；上下边缘不判定（菜单栏 / Dock 侧有正常交互）。
    private static let edgeTolerance: CGFloat = 1

    /// 返回光标所在的 Online 显示器 ID；光标在左右边缘 1pt 内或落在全部显示器之外
    ///（UC 的 iPad / 桥接期）时返回 nil——绝不兜底本机显示器，亮度键放行给系统
    /// 由 macOS 原生接管（光标在哪系统调哪）。
    /// 真实光标位置（CG 坐标系：主屏左上为原点，y 向下）。
    /// 不能用 `CGEvent(source: nil)?.location`：在 CGEventTap 回调期间它可能返回当前
    /// 键盘 / NX_SYSDEFINED 事件的坐标而非鼠标位置，导致目标屏误判、亮度键放行给系统。
    private static func cursorPoint() -> CGPoint? {
        let p = NSEvent.mouseLocation  // AppKit 坐标系：主屏左下为原点，y 向上
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        return CGPoint(x: p.x, y: mainHeight - p.y)
    }

    static func cursorDisplayID() -> CGDirectDisplayID? {
        guard let point = cursorPoint() else { return nil }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == CGError.success else { return nil }
        for i in 0..<Int(count) where CGRectContainsPoint(CGDisplayBounds(ids[i]), point) {
            let b = CGDisplayBounds(ids[i])
            if point.x <= b.minX + edgeTolerance || point.x >= b.maxX - edgeTolerance {
                return nil  // 钉边：UC 光标形态，视为不在屏幕上
            }
            return ids[i]
        }
        return nil
    }

    /// 目标显示器：光标所在、且归 #02 管辖（外接 + 非 Apple + 有 DDC）。
    /// 光标在内建屏 / iPad Sidecar / Apple 外接屏上时返回 nil，按键放行给 macOS 原生；
    /// 不落空到其它显示器（不做「退回第一台外接」的回退）。
    static func target() -> DisplayDevice? {
        DDCController.shared.ddcDisplay(for: cursorDisplayID())
    }

    /// 诊断用：光标坐标 + 命中的是哪台屏（含「贴边」形态）。
    /// 亮度键落空时必须能一眼看出「是光标压根在 Mi 上，还是解析错了」——
    /// 用户报「指针在 Sidecar 上却改了主屏」时，光靠 ddc 日志分不清这两种。
    static func cursorDescription() -> String {
        guard let point = cursorPoint() else { return "光标=?（无事件源）" }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == CGError.success else {
            return "光标=(\(Int(point.x)),\(Int(point.y))) 屏列表不可读"
        }
        for i in 0..<Int(count) {
            let b = CGDisplayBounds(ids[i])
            guard CGRectContainsPoint(b, point) else { continue }
            let pinned = point.x <= b.minX + edgeTolerance || point.x >= b.maxX - edgeTolerance
            return "光标=(\(Int(point.x)),\(Int(point.y))) 屏=\(name(for: ids[i]))\(pinned ? "（贴左右边）" : "")"
        }
        return "光标=(\(Int(point.x)),\(Int(point.y))) 屏=无（出界）"
    }

    /// 显示器的可读名称（优先用 NSScreen 的本地化名称）。
    static func name(for id: CGDirectDisplayID) -> String {
        for screen in NSScreen.screens {
            if let number = screen.deviceDescription[NSDeviceDescriptionKey(rawValue: "NSScreenNumber")] as? NSNumber,
               number.uint32Value == id {
                return screen.localizedName
            }
        }
        return "Display \(id)"
    }
}
