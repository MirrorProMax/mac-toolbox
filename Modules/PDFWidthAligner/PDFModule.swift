import AppKit
import SwiftUI

/// 05 PDF 宽度对齐模块。能力：文件处理 + 设置。
/// 拖入文件后宿主从 fileHandlingSpec 取出功能，弹出功能选择列表。
final class PDFModule: ToolkitModule {
    let code = "05"
    let name = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let summary = "把 PDF 每页按最宽页等比对齐。把文件拖到菜单栏图标即可使用。"
    let capabilities: ModuleCapabilities = [.fileHandling, .settings]

    let fileHandlingSpec: FileHandlingSpec?
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(PDFSettings()) }

    init() {
        self.fileHandlingSpec = FileHandlingSpec(features: [PDFWidthAlignFeature()])
    }
}

private struct PDFSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("把 PDF 文件或文件夹拖到菜单栏工具箱图标，展开的收集容器会列出可用功能，选择 #05 即可处理。")
                .foregroundStyle(.secondary)
            GroupBox("依赖状态") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(PDFWidthAlignFeature.dependencySummary).font(.callout)
                    Text("如需更换解释器，可设置环境变量 MACTOOLKIT_PYTHON 指向已安装 PyMuPDF 的 python3。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            Spacer()
        }
    }
}
