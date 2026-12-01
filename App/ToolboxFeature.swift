import AppKit
import Foundation

/// 工具箱功能的统一编号与元信息。
/// 菜单、设置窗口、文件功能选择弹窗共用本枚举，保证编号在三处完全一致。
/// 新增功能时在这里追加一个 case，编号顺延即可。
enum ToolboxFeature: Int, CaseIterable, Identifiable {
    case windowReset = 1
    case adaptiveCenter = 2
    case mediaAssistant = 3
    case exitLock = 4
    case pdfWidthAlign = 5
    case safariImageSaver = 6

    var id: Int { rawValue }

    /// 两位数字编号，如 "01"。
    var code: String { String(format: "%02d", rawValue) }

    var name: String {
        switch self {
        case .windowReset:      return "复位当前窗口"
        case .adaptiveCenter:   return "自适应居中"
        case .mediaAssistant:   return "媒体助手"
        case .exitLock:         return "退出锁"
        case .pdfWidthAlign:    return "PDF 宽度对齐"
        case .safariImageSaver: return "Safari 图片保存"
        }
    }

    var symbolName: String {
        switch self {
        case .windowReset:      return "rectangle.center.inset.filled"
        case .adaptiveCenter:   return "circle.grid.2x2"
        case .mediaAssistant:   return "speaker.wave.2"
        case .exitLock:         return "lock"
        case .pdfWidthAlign:    return "rectangle.on.rectangle.angled"
        case .safariImageSaver: return "puzzlepiece.extension"
        }
    }

    var summary: String {
        switch self {
        case .windowReset:      return "把当前窗口复位到预设尺寸与位置。"
        case .adaptiveCenter:   return "激活或跨屏时自动居中，可单独显示一个菜单栏图标。"
        case .mediaAssistant:   return "用显示器 OSD 控制外接显示器的亮度与音量，并在音频切走时自动切回。"
        case .exitLock:         return "拦截 Cmd+Q，需要确认后才退出，避免误操作。"
        case .pdfWidthAlign:    return "把 PDF 每页按最宽页等比对齐。把文件拖到菜单栏图标即可使用。"
        case .safariImageSaver: return "Safari 扩展：Option+单击图片直接保存。需单独构建并在 Safari 中启用。"
        }
    }

    /// 菜单项标题，如 "01  复位当前窗口"。两个空格便于与名称区分。
    var menuTitle: String { "\(code)  \(name)" }
}
