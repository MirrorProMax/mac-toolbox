import AppKit
import CoreGraphics
import Foundation

/// #02-3 家庭亮度 0% 的软件调暗层（方案 2：DDC 背光归零之上再叠一层「图像归零」）。
///
/// 原理：给每台跟随屏盖一个全屏黑色 NSWindow，直接把**帧缓冲内容**压成纯黑。
/// 这是纯 Mac 侧动作，只改送显的图像、不碰显示器控制板与电源码，因此不会花屏
/// （对照：0xD6 电源码会让控制板断电重启、视频链路断训 → 花屏）。
///
/// 为什么不用 gamma 表（CGSetDisplayTransferByTable）：
/// - macOS 26/27 上对新机型（M5 等）被静默忽略——API 返回成功、读回也正确，
///   但显示管线不应用，且帧缓冲不变导致程序侧无法验证视觉是否生效；
/// - 黑窗口是确定生效的窗口合成机制，截图即可验证，无机型兼容风险。
///
/// 层级与事件：
/// - level = CGShieldingWindowLevel：盖住菜单栏与所有普通窗口；
/// - ignoresMouseEvents = true：鼠标/按键穿透给 CGEventTap 唤醒监听；
/// - canJoinAllSpaces：切 Space 不被系统切走露出画面。
enum SoftwareDimmer {
    /// displayID → 黑窗口。仅主线程访问（调用方都已在主线程）。
    private static var windows: [CGDirectDisplayID: NSWindow] = [:]

    /// 盖黑指定显示器。重复调用幂等（已有的窗口不重建）。
    static func dim(_ displayIDs: [CGDirectDisplayID]) {
        // CG 坐标左上原点，NSWindow contentRect 用 Cocoa 左下原点：按全局高度翻转 Y。
        let globalMaxY = NSScreen.screens.map { $0.frame.maxY }.max() ?? 0
        for id in displayIDs {
            guard windows[id] == nil else { continue }
            let cg = CGDisplayBounds(id)
            guard cg.width > 0, cg.height > 0 else { continue }
            let frame = NSRect(x: cg.origin.x,
                               y: globalMaxY - cg.origin.y - cg.height,
                               width: cg.width, height: cg.height)
            let window = NSWindow(contentRect: frame,
                                  styleMask: [.borderless],
                                  backing: .buffered,
                                  defer: false)
            window.backgroundColor = .black
            window.isOpaque = true
            window.ignoresMouseEvents = true
            window.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
            window.collectionBehavior = [.canJoinAllSpaces]
            window.orderFrontRegardless()
            windows[id] = window
        }
        if !windows.isEmpty {
            Diag.log("软件调暗：已盖黑 \(windows.count) 台屏")
        }
    }

    /// 移除全部黑窗口（唤醒 / 桥停用时调用）。幂等。
    static func undim() {
        guard !windows.isEmpty else { return }
        for window in windows.values {
            window.orderOut(nil)
        }
        windows.removeAll()
        Diag.log("软件调暗：已移除全部黑窗口")
    }
}
