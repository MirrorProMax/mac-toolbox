import AppKit
import Foundation

/// 一个「可接收文件」的功能。新增文件类功能时实现本协议并在 `FileFeatureRegistry` 注册即可。
protocol FileFeature: AnyObject {
    /// 稳定标识，用于菜单项 target / 日志。
    var id: String { get }
    /// 菜单显示名。
    var title: String { get }
    /// 菜单栏图标（SF Symbol）。
    var symbolName: String { get }
    /// 一句话说明，显示在功能选择弹窗里。
    var detail: String { get }
    /// 这批文件是否适合本功能（决定是否出现在候选列表）。
    func accepts(_ urls: [URL]) -> Bool
    /// 执行功能。回调用于把结果提示给用户（在主线程调用）。
    func run(_ urls: [URL], then: @escaping (FileFeatureResult) -> Void)
}

struct FileFeatureResult {
    let title: String
    let message: String
    let isError: Bool

    static func ok(_ title: String, _ message: String) -> FileFeatureResult {
        FileFeatureResult(title: title, message: message, isError: false)
    }

    static func error(_ title: String, _ message: String) -> FileFeatureResult {
        FileFeatureResult(title: title, message: message, isError: true)
    }
}

/// 文件功能注册表。目前只有 PDF 宽度对齐；后续功能只需在此追加。
final class FileFeatureRegistry {
    static let shared = FileFeatureRegistry()

    private(set) var features: [FileFeature] = []

    private init() {
        features = [PDFWidthAlignFeature()]
    }

    /// 按当前拖入的文件过滤出可用功能。
    func available(for urls: [URL]) -> [FileFeature] {
        guard !urls.isEmpty else { return [] }
        return features.filter { $0.accepts(urls) }
    }
}
