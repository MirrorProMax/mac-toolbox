import Foundation
import CoreGraphics
import ApplicationServices
import os

/// 诊断日志：走系统统一日志（os_log），不写文件、不联网。
/// 仅在「点击菜单栏复位 / 首次激活摆正」这类显式动作路径上产生条目，
/// 常驻轮询不产生任何日志。查看方式：
///
///     log stream --level debug --predicate 'subsystem == "com.example.mactoolbox.windowresetter"'
///
/// 目的：企业微信 IKTTJ7 类问题已修复两版仍复现，需真机数据定位
/// 「有效布局帧」链路（写入 → 回读 → 记忆 → 判定）哪一环失真。
enum Diag {
    private static let logger = Logger(subsystem: "com.example.mactoolbox.windowresetter", category: "diag")

    /// 诊断日志镜像文件（排查吸附动画问题时临时启用）：与 os_log 同步追加一行，
    /// 便于用 `cat` 直接读取而不依赖 `log stream`（后者在沙盒终端里跑不了）。
    private static let mirrorURL = URL(fileURLWithPath: "/tmp/mactoolbox_diag.log")

    /// 镜像限容：超过 8MB 滚动到 mactoolbox_diag.old（覆盖旧档），防止无限增长。
    private static let mirrorMaxBytes: UInt64 = 8 * 1024 * 1024

    static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        let line = "\(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)) \(message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: mirrorURL.path) {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: mirrorURL.path),
                   let size = attrs[.size] as? UInt64, size > mirrorMaxBytes {
                    let oldURL = mirrorURL.deletingPathExtension().appendingPathExtension("old")
                    try? FileManager.default.removeItem(at: oldURL)
                    try? FileManager.default.moveItem(at: mirrorURL, to: oldURL)
                }
                if let fh = try? FileHandle(forWritingTo: mirrorURL) {
                    defer { try? fh.close() }
                    _ = try? fh.seekToEnd()
                    fh.write(data)
                }
            } else {
                try? data.write(to: mirrorURL)
            }
        }
    }

    /// 读取窗口所属进程 pid。
    static func windowPID(_ window: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return nil }
        return pid
    }

    /// 用 CoreGraphics 窗口列表读取窗口在屏幕上的**实际渲染帧**（左上原点全局坐标）。
    ///
    /// 与 AX 回读互为对照：AX 回读反映的是 App 向系统上报 / 接受的请求值，
    /// CG 窗口列表反映的是合成器实际呈现的值。两者显著偏离（宽度差 > 2pt）
    /// 即证明「AX 回读说谎」——正是企业微信类 App 记错有效布局帧的头号嫌疑。
    /// 按「同 pid + 尺寸与 x 最接近」匹配窗口；仅供诊断，不参与布局写入。
    static func cgRenderedFrame(for window: AXUIElement) -> CGRect? {
        guard let pid = windowPID(window), let axFrame = WindowManager.getFrame(window) else { return nil }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        var best: (frame: CGRect, distance: CGFloat)?
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int,
                  ownerPID == Int(pid) else { continue }
            guard let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"],
                  let w = b["Width"], let h = b["Height"],
                  w > 50, h > 50 else { continue }
            let frame = CGRect(x: x, y: y, width: w, height: h)
            // CG 与 AX 帧的 y 原点不同，匹配时只比宽度、高度与 x（诊断场景足够）。
            let distance = abs(frame.width - axFrame.width)
                + abs(frame.height - axFrame.height)
                + abs(frame.origin.x - axFrame.origin.x)
            if best == nil || distance < best!.distance {
                best = (frame, distance)
            }
        }
        return best?.frame
    }
}
