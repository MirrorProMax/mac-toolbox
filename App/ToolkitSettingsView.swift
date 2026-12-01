import AppKit
import SwiftUI

/// 总设置窗口当前选中的模块编号。用 ObservableObject 保存，避免命令行 swiftc 下 @State 宏插件缺失。
final class SettingsSelection: ObservableObject {
    static let shared = SettingsSelection()
    @Published var selectedCode: String = ModuleRegistry.shared.modules.first?.code ?? ""
    private init() {}
}

/// 工具箱总设置窗口：左侧是已编译模块列表（带编号），右侧是该模块的设置面板。
/// 本类不认识任何具体模块，全部由 ModuleRegistry 驱动。
struct ToolkitSettingsView: View {
    @ObservedObject private var selection = SettingsSelection.shared

    private var modules: [ToolkitModule] { ModuleRegistry.shared.modules }

    var body: some View {
        HSplitView {
            featureList.frame(minWidth: 210, idealWidth: 230, maxWidth: 260)
            detail.frame(minWidth: 480, idealWidth: 560)
        }
        .onAppear {
            if !modules.contains(where: { $0.code == selection.selectedCode }) {
                selection.selectedCode = modules.first?.code ?? ""
            }
        }
    }

    private var featureList: some View {
        List(modules, id: \.code) { module in
            Button {
                selection.selectedCode = module.code
            } label: {
                HStack(spacing: 8) {
                    Text(module.code)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Image(systemName: module.symbolName).frame(width: 20)
                    Text(module.name)
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 5).padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selection.selectedCode == module.code ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var detail: some View {
        if let module = modules.first(where: { $0.code == selection.selectedCode }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Text(module.code)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(module.name).font(.title2.bold())
                        Text(module.summary).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Divider()
                if let pane = module.settingsView() {
                    pane
                } else {
                    Text("该模块没有可配置项。")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Text("当前构建没有已启用的模块。")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
