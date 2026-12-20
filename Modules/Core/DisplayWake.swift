import AppKit
import IOKit
import IOKit.pwr_mgt

/// #02-3 接入 Home Assistant：显示器唤醒/息屏 + 阻止 Mac 睡眠。
///
/// 「电源开关」语义（用户定义）：开关本质上控制的是 Mac——
/// - ON：向 Mac 注入用户活动 → 显示器跟着点亮；
/// - OFF：让显示器息屏，Mac 本体保持运行（显示器跟着 Mac 联动）。
///
/// 阻止睡眠：HA 桥开着时挂 IOPM 空闲睡眠断言，保证息屏期间 Mac 本体仍可执行命令。
enum DisplayWake {
    /// 合成鼠标微动，点亮息屏中的显示器。线程安全（CGEvent 可在任意线程 post）。
    static func wakeDisplay() {
        let cocoa = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first else { return }
        let p = CGPoint(x: cocoa.x, y: screen.frame.height - cocoa.y)   // Cocoa → CG 坐标翻转
        postMouseMoved(CGPoint(x: p.x + 1, y: p.y))
        postMouseMoved(p)
    }

    /// 让显示器息屏（不睡 Mac 本体）。
    /// DDC 电源码（VCP 0xD6）不用于此通道：显示器深度省电后 DDC 停止应答，有失联风险。
    /// 主通道：IODisplayWrangler 请求息屏（用户会话权限即可，无需 root）；
    /// 兜底：`pmset displaysleepnow`。两条路径实际效果待联调在本机验证。
    static func sleepDisplay() {
        let wrangler = IOServiceGetMatchingService(kIOMainPortDefault,
                                                   IOServiceMatching("IODisplayWrangler"))
        if wrangler != 0 {
            let ok = IORegistryEntrySetCFProperty(wrangler,
                                                  "IORequestDisplaySleep" as CFString,
                                                  kCFBooleanTrue)
            IOObjectRelease(wrangler)
            if ok == kIOReturnSuccess {
                Diag.log("显示器息屏：IODisplayWrangler 请求成功")
                return
            }
            Diag.log("IODisplayWrangler 请求失败 ret=\(ok)，走 pmset 兜底")
        } else {
            Diag.log("未找到 IODisplayWrangler，走 pmset 兜底")
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["displaysleepnow"]
        do {
            try task.run()
        } catch {
            Diag.log("pmset displaysleepnow 执行失败：\(error.localizedDescription)")
        }
    }

    // MARK: - DDC 硬关屏（#02-3 家庭亮度 0%）

    /// 对指定屏写 DDC 0xD6=0x02（standby）：断背光、控制板重启后恢复。
    /// 本机 Mi Monitor 2026-12-20 实测：写后 DDC 通道失联=屏幕真正熄灭；
    /// 写回 0x01 后约 3s 屏幕自行点亮。与 Mac 侧 IODisplayWrangler 不同，
    /// 这条路径绕过 UURemote 等持续注入的 UserIsActive，熄屏必定生效。
    static func powerOff(_ displays: [DisplayDevice]) {
        for d in displays {
            let result = DDCController.shared.writeVCPOnly(VCPCode.power, value: 0x02, on: d.id)
            if case .failure(let e) = result {
                Diag.log("DDC 关屏失败 display=\(d.id)：\(e.localizedDescription)")
            }
        }
        Diag.log("DDC 硬关屏：已对 \(displays.count) 台屏写 0xD6=0x02")
    }

    /// 对指定屏写 DDC 0xD6=0x01（on）点亮。显示器重启期间进程内旧 IOAVService 句柄失效，
    /// 故唤醒方在延迟写亮度前必须 `DDCController.shared.invalidate()` 重新枚举。
    static func powerOn(_ displays: [DisplayDevice]) {
        for d in displays {
            let result = DDCController.shared.writeVCPOnly(VCPCode.power, value: 0x01, on: d.id)
            if case .failure(let e) = result {
                Diag.log("DDC 点亮失败 display=\(d.id)：\(e.localizedDescription)")
            }
        }
        Diag.log("DDC 硬唤醒：已对 \(displays.count) 台屏写 0xD6=0x01")
    }

    private static func postMouseMoved(_ p: CGPoint) {
        // mouseMoved 事件不使用鼠标键参数，惯例传 .left（CoreGraphics 忽略）。
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private static var assertionID: IOPMAssertionID = 0

    /// 开 / 关「阻止 Mac 空闲睡眠」断言。重复调用幂等。
    static func setPreventSleep(_ on: Bool) {
        if on {
            guard assertionID == 0 else { return }
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Mac 工具箱 #02-3 接入 Home Assistant" as CFString,
                &id)
            if result == kIOReturnSuccess { assertionID = id }
        } else {
            guard assertionID != 0 else { return }
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }
}
