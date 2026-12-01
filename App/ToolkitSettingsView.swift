import AppKit
import SwiftUI

/// 总设置窗口当前选中的功能。用 ObservableObject 保存，避免命令行 swiftc 编译下 @State 宏插件缺失。
final class SettingsSelection: ObservableObject {
    static let shared = SettingsSelection()
    @Published var selected: ToolboxFeature = .windowReset
    private init() {}
}

/// 工具箱总设置窗口：左侧是按编号排列的功能列表，右侧是对应功能的设置/说明。
struct ToolkitSettingsView: View {
    @ObservedObject private var selection = SettingsSelection.shared

    var body: some View {
        HSplitView {
            featureList
                .frame(minWidth: 210, idealWidth: 230, maxWidth: 260)
            detail
                .frame(minWidth: 480, idealWidth: 560)
        }
    }

    private var featureList: some View {
        List(ToolboxFeature.allCases) { feature in
            Button {
                selection.selected = feature
            } label: {
                HStack(spacing: 8) {
                    Text(feature.code)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Image(systemName: feature.symbolName)
                        .frame(width: 20)
                    Text(feature.name)
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selection.selected == feature ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Text(selection.selected.code)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(selection.selected.name)
                        .font(.title2.bold())
                    Text(selection.selected.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()

            switch selection.selected {
            case .windowReset, .adaptiveCenter:
                SettingsView(embedded: true)
            case .mediaAssistant:
                MediaAssistantSettingsPane()
            case .exitLock:
                ExitLockSettingsPane()
            case .pdfWidthAlign:
                PDFSettingsPane()
            case .safariImageSaver:
                SafariSettingsPane()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 各功能说明面板

private struct MediaAssistantSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("媒体助手在后台运行，没有独立图标，操作入口在工具箱菜单的 \(ToolboxFeature.mediaAssistant.code) 项里。")
                .foregroundStyle(.secondary)

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("立即检查") { MediaAssistantService.shared.checkNow() }
                    Button("切回 HomePod") { MediaAssistantService.shared.switchBack() }
                    Button("亮度 +1") { MediaAssistantService.shared.brightnessUp() }
                    Button("音量 +1") { MediaAssistantService.shared.volumeUp() }
                }
                .padding(8)
            }

            GroupBox("运行状态") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("辅助功能权限")
                        Spacer()
                        Text(AXIsProcessTrusted() ? "已授予" : "未授予")
                            .foregroundStyle(AXIsProcessTrusted() ? .green : .orange)
                    }
                    Text("若权限未授予，请到 系统设置 › 隐私与安全性 › 辅助功能 勾选「Mac 工具箱」后重启 App。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }
            Spacer()
        }
    }
}

private struct ExitLockSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("退出锁拦截 Cmd+Q，避免误退出。详细规则在其专属设置窗口里。")
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("打开退出锁详细设置…") { ExitLockService.shared.showPreferences() }
                Button("打开诊断日志") { ExitLockService.shared.showDiagnosticLog() }
            }

            GroupBox("权限") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("辅助功能权限")
                        Spacer()
                        Text(AXIsProcessTrusted() ? "已授予" : "未授予")
                            .foregroundStyle(AXIsProcessTrusted() ? .green : .orange)
                    }
                    Text("拦截 Cmd+Q 依赖辅助功能权限，未授予时该防护不会生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }
            Spacer()
        }
    }
}

private struct PDFSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("把 PDF 文件或文件夹拖到菜单栏工具箱图标，展开的收集容器会列出可用功能，选择 \(ToolboxFeature.pdfWidthAlign.code) 即可处理。")
                .foregroundStyle(.secondary)

            GroupBox("依赖状态") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(PDFWidthAlignFeature.dependencySummary)
                        .font(.callout)
                    Text("如需更换解释器，可设置环境变量 MACTOOLKIT_PYTHON 指向已安装 PyMuPDF 的 python3。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }
            Spacer()
        }
    }
}

private struct SafariSettingsPane: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Safari 图片保存是 Safari Web Extension，无法并入菜单栏 App，需单独构建并在 Safari 中启用。")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("1. 进入 Modules/SafariImageSaver/OptionClickSaver")
                Text("2. 运行 bash build_without_xcode.sh")
                Text("3. 把生成的 App 拖入「应用程序」并打开一次")
                Text("4. Safari › 设置 › 扩展 › 勾选 Option Click Saver")
            }
            .font(.callout)

            Button("在访达中显示模块目录") {
                let root = Bundle.main.bundleURL.deletingLastPathComponents(3)
                    .appendingPathComponent("Modules/SafariImageSaver/OptionClickSaver")
                NSWorkspace.shared.activateFileViewerSelecting([root])
            }
            Spacer()
        }
    }
}

private extension URL {
    func deletingLastPathComponents(_ count: Int) -> URL {
        var url = self
        for _ in 0..<count { url = url.deletingLastPathComponent() }
        return url
    }
}
