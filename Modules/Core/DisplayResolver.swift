import Foundation
import AppKit
import CoreGraphics

/// 光标所在显示器解析：按键触发时按当前鼠标位置决定控制哪台显示器。
enum DisplayResolver {
    /// UC（连续互通键鼠）判定参数：光标被钉在显示器边缘 ±2pt 内、且本机鼠标事件
    /// 已停 0.6s 以上 → 判定光标在 UC 设备上。
    ///
    /// 实测签名（2026-12-07 00:56）：光标经 UC 移到 iPad 后，macOS 把本机虚拟光标
    /// **冻结在跨出的那条边上**（x=1919.98，屏幕宽 1920），既不出边界、也不跟随
    /// iPad 上的移动，且本机不再产生鼠标移动事件——于是「坐标仍在显示器内」，
    /// 亮度键全部错误地落到本机外接显示器。2026-12-04 的「坐标在显示器之外 → nil」
    /// 防御对 UC 不成立（那只对坐标真出界的形态有效）。
    private static let ucEdgeTolerance: CGFloat = 2
    private static let ucQuietSeconds: TimeInterval = 0.6

    /// 本机最后一次鼠标移动事件时刻（listen-only tap 维护；UC 期间事件停止）。
    private static var lastMouseMoveAt = Date.distantPast
    private static var mouseTapInstalled = false
    private static var mouseTap: CFMachPort?
    private static let lock = NSLock()

    /// 返回光标所在的 Online 显示器 ID。
    ///
    /// 两类情况返回 nil：
    /// 1. 坐标落在全部本机显示器之外——UC 老形态 / 桥接期（2026-12-04）；
    /// 2. UC 新形态：坐标钉在显示器边缘且本机鼠标事件已停（2026-12-07）。
    /// 两者都绝不能兜底本机显示器，否则光标在 iPad 上按键会错误地调本机屏幕。
    /// 光标在 UC / Sidecar 的 iPad 上时，亮度键放行给系统由 macOS 原生接管。
    static func cursorDisplayID() -> CGDirectDisplayID? {
        installMouseTapIfNeeded()
        guard let event = CGEvent(source: nil) else { return nil }
        let point = event.location
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == CGError.success else { return nil }
        for i in 0..<Int(count) where CGRectContainsPoint(CGDisplayBounds(ids[i]), point) {
            if isLikelyOnUniversalControl(point, displayID: ids[i]) { return nil }
            return ids[i]
        }
        return nil
    }

    /// 目标显示器：光标所在且支持 DDC；光标在无 DDC 的屏（iPad / 内建屏）上时
    /// 返回 nil，按键不落空到其它显示器（不做「退回第一台外接」的回退）。
    static func target() -> DisplayDevice? {
        DDCController.shared.ddcDisplay(for: cursorDisplayID())
    }

    /// UC 判定：本机鼠标事件已停 + 光标钉在边缘。
    /// 误伤面被压到「屏幕四周 2pt、静止 0.6s 以上」的细边内；副作用只是亮度键放行给系统。
    private static func isLikelyOnUniversalControl(_ point: CGPoint, displayID: CGDirectDisplayID) -> Bool {
        lock.lock()
        let quiet = Date().timeIntervalSince(lastMouseMoveAt) > ucQuietSeconds
        lock.unlock()
        guard quiet else { return false }
        let b = CGDisplayBounds(displayID)
        let atEdge = point.x <= b.minX + ucEdgeTolerance || point.x >= b.maxX - ucEdgeTolerance
            || point.y <= b.minY + ucEdgeTolerance || point.y >= b.maxY - ucEdgeTolerance
        return atEdge
    }

    /// listen-only 鼠标 tap：只为记录「本机最近一次鼠标移动时刻」。
    /// listen-only 不消费事件，无权限时建立失败则 UC 检测自动退化关闭（保持旧行为）。
    private static func installMouseTapIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !mouseTapInstalled else { return }
        mouseTapInstalled = true
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.leftMouseDragged.rawValue)
            | (1 << CGEventType.rightMouseDragged.rawValue)
            | (1 << CGEventType.otherMouseDragged.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                          place: .headInsertEventTap,
                                          options: .listenOnly,
                                          eventsOfInterest: mask,
                                          callback: { _, type, _, _ -> Unmanaged<CGEvent>? in
                                              switch type {
                                              case .tapDisabledByTimeout, .tapDisabledByUserInput:
                                                  DisplayResolver.reenableMouseTap()
                                              case .mouseMoved, .leftMouseDragged,
                                                   .rightMouseDragged, .otherMouseDragged:
                                                  DisplayResolver.noteLocalMouseMove()
                                              default: break
                                              }
                                              return nil
                                          },
                                          userInfo: nil) else {
            Diag.log("DisplayResolver：鼠标 tap 建立失败，UC 边缘检测停用")
            return
        }
        mouseTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// tap 被系统超时禁用后的自动重启（listen-only 也可能发生）。
    private static func reenableMouseTap() {
        lock.lock()
        let tap = mouseTap
        lock.unlock()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private static func noteLocalMouseMove() {
        lock.lock()
        lastMouseMoveAt = Date()
        lock.unlock()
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
