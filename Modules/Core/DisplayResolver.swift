import Foundation
import AppKit
import CoreGraphics

/// 光标所在显示器解析：按键触发时按当前鼠标位置决定控制哪台显示器。
enum DisplayResolver {
    /// 返回光标所在的 Online 显示器 ID。
    static func cursorDisplayID() -> CGDirectDisplayID? {
        guard let event = CGEvent(source: nil) else { return nil }
        let point = event.location
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == CGError.success else { return nil }
        for i in 0..<Int(count) where CGRectContainsPoint(CGDisplayBounds(ids[i]), point) {
            return ids[i]
        }
        return count > 0 ? CGMainDisplayID() : nil
    }

    /// 目标显示器：光标所在且支持 DDC；光标在无 DDC 的屏（iPad / 内建屏）上时
    /// 返回 nil，按键不落空到其它显示器（不做「退回第一台外接」的回退）。
    static func target() -> DisplayDevice? {
        DDCController.shared.ddcDisplay(for: cursorDisplayID())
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
