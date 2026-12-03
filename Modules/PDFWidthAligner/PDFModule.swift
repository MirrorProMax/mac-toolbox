import AppKit
import SwiftUI

/// #04 PDF 宽度对齐模块。能力：文件处理 + 菜单 + 设置。
/// 拖入文件后宿主从 fileHandlingSpec 取出功能，弹出功能选择列表。
final class PDFModule: ToolboxModule {
    let code = "04"
    let name = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let summary = "把 PDF 每页按最宽页等比对齐。拖动文件或拖到工具箱图标上展开接收区域（自动显示可在菜单 / 设置切换）。"
    let capabilities: ModuleCapabilities = [.fileHandling, .menu, .settings]

    let fileHandlingSpec: FileHandlingSpec?
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(PDFSettings()) }

    /// 菜单里 #04 就一条：勾选状态的「自动显示」开关，点击切换。
    /// （宿主对单条目菜单自动加「#04 」前缀，直接放到顶级。）
    /// 接收区域本身仍可随时把文件拖到工具箱图标上打开，不依赖这个开关。
    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let on = Preferences.dropZoneAutoShow
        let item = NSMenuItem(title: "PDF 拖入区自动显示",
                              action: #selector(toggleAutoShow),
                              keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        item.toolTip = "开始拖动文件时自动展开接收区域；勾选状态即当前开关。"
        return [item]
    }

    init() {
        self.fileHandlingSpec = FileHandlingSpec(features: [PDFWidthAlignFeature()])
    }

    @objc private func toggleAutoShow() {
        Preferences.setDropZoneAutoShow(!Preferences.dropZoneAutoShow)
    }
}

private struct PDFSettings: View {
    @AppStorage(Preferences.dropZoneAutoShowKey) private var autoShow = Preferences.dropZoneAutoShowDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("把 PDF 或文件夹拖到工具箱图标上（或开始拖动时自动展开的接收区域），输出与原文件同目录，命名为「原名_对齐宽度.pdf」，同名文件会跳过。")
                .foregroundStyle(.secondary)
            GroupBox("接收区域") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("拖动文件时自动显示", isOn: $autoShow)
                        .help("开始拖动文件时在工具箱图标下方自动展开接收区域。与菜单 #04 的开关是同一个设置。")
                    Text("关闭后，仍可把文件拖到工具箱图标上打开接收区域。菜单 #04 可直接切换本开关。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            Spacer()
        }
    }
}
