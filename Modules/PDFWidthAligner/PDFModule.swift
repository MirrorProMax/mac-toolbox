import AppKit
import SwiftUI

/// 06 PDF 宽度对齐模块。能力：文件处理 + 设置。
/// 拖入文件后宿主从 fileHandlingSpec 取出功能，弹出功能选择列表。
final class PDFModule: ToolboxModule {
    let code = "04"
    let name = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let summary = "把 PDF 每页按最宽页等比对齐。拖动文件或点菜单 #04 展开接收区域（自动显示可在设置关闭）。"
    let capabilities: ModuleCapabilities = [.fileHandling, .settings]

    let fileHandlingSpec: FileHandlingSpec?
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(PDFSettings()) }

    init() {
        self.fileHandlingSpec = FileHandlingSpec(features: [PDFWidthAlignFeature()])
    }
}

private struct PDFSettings: View {
    @AppStorage(Preferences.dropZoneAutoShowKey) private var autoShow = Preferences.dropZoneAutoShowDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("把 PDF 或文件夹拖入图标下方的接收区域，或在菜单里点 #04 · 拖入文件…展开该区域。输出与原文件同目录，命名为「原名_对齐宽度.pdf」，同名文件会跳过。")
                .foregroundStyle(.secondary)
            GroupBox("接收区域") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("拖动文件时自动显示", isOn: $autoShow)
                        .help("开始拖动文件时在工具箱图标下方自动展开接收区域。关闭后仍可点菜单 #04 或拖到图标上展开。")
                    Text("关闭后，仍可通过菜单「#04 · 拖入文件…」或拖到工具箱图标上打开。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            Spacer()
        }
    }
}
