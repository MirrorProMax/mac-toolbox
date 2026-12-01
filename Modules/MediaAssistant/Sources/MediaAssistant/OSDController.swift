import Foundation
import CoreGraphics

/// OSD 显示：按用户偏好关闭（macOS 27 上系统 OSD 进度条恒 0、自绘 OSD 观感不佳）。
/// 音量/亮度调节本身通过 DDC 真实生效，不依赖 OSD 反馈。
enum OSDController {
    enum Kind {
        case brightness
        case volume
        case mute
    }

    static func show(_ kind: Kind, value: Int, total: Int, on displayID: CGDirectDisplayID?) {
        // 不显示 OSD
    }

    static func showBrightness(value: Int, total: Int = 100) {
        // 不显示 OSD
    }
}
