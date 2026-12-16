import AppKit

/// #04 PDF 宽度对齐模块。能力：文件处理。
/// 拖入文件后宿主从 fileHandlingSpec 取出功能，弹出功能选择列表。
/// 接收区域是所有文件类功能共用的 App 层组件，开关归属「应用设置 → 文件投放区」，
/// 本模块不再持有菜单 / 设置能力；菜单里由宿主统一给出「#04 · 拖入文件…」入口。
final class PDFModule: ToolboxModule {
    let code = "04"
    let name = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let summary = "把 PDF 每页按最宽页等比对齐。"
    let capabilities: ModuleCapabilities = [.fileHandling]

    let fileHandlingSpec: FileHandlingSpec?

    init() {
        self.fileHandlingSpec = FileHandlingSpec(features: [PDFWidthAlignFeature()])
    }
}
