import AppKit
import SwiftUI

/// 总设置窗口当前选中的模块编号。用 ObservableObject 保存，避免命令行 swiftc 下 @State 宏插件缺失。
/// 选中项持久化到 UserDefaults（键 `settingsSelectedModule`）：重开设置窗口恢复上次看的功能，
/// 不再每次重置为 #01（2026-12-07 用户要求）。onAppear 会校验保存的编号仍然存在。
final class SettingsSelection: ObservableObject {
    static let shared = SettingsSelection()
    static let selectionDidChange = Notification.Name("settingsSelectionDidChange")
    @Published var selectedCode: String = ModuleRegistry.shared.modules.first?.code ?? "" {
        didSet {
            UserDefaults.standard.set(selectedCode, forKey: Self.storageKey)
            NotificationCenter.default.post(name: Self.selectionDidChange, object: nil)
        }
    }
    private static let storageKey = "settingsSelectedModule"
    private init() {
        if let saved = UserDefaults.standard.string(forKey: Self.storageKey) {
            selectedCode = saved
        }
    }
}

/// 工具箱总设置窗口。左侧分两段：
/// - App：整个应用的设置（如开机启动），由宿主自己渲染；
/// - 功能模块：显示全部功能模块，有无设置项都列出。
struct ToolboxSettingsView: View {
    @ObservedObject private var selection = SettingsSelection.shared
    private let appEntryCode = "__app__"

    /// 所有功能都在设置列表里露面，是否有设置项不影响可见性。
    private var modules: [ToolboxModule] {
        ModuleRegistry.shared.modules
    }

    var body: some View {
        HSplitView {
            featureList.frame(minWidth: 210, idealWidth: 230, maxWidth: 260)
            detail.frame(minWidth: 480, idealWidth: 560)
        }
        // 设置窗口统一 SF Mono：SF Mono 无中文字形，中文自动回退到系统默认中文字体，
        // 非中文（数字/字母/路径/符号）即等宽。子节点显式设字体的地方同样用 monospaced design。
        .font(.system(.body, design: .monospaced))
        .onAppear {
            if selection.selectedCode != appEntryCode,
               !modules.contains(where: { $0.code == selection.selectedCode }) {
                selection.selectedCode = modules.first?.code ?? appEntryCode
            }
        }
    }

    private var featureList: some View {
        List {
            Button {
                selection.selectedCode = appEntryCode
            } label: {
                HStack(spacing: 8) {
                    Text("App")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Image(systemName: "gearshape").frame(width: 20)
                    Text("应用设置")
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 6).padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selection.selectedCode == appEntryCode ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Section("功能模块") {
                ForEach(modules, id: \.code) { module in
                    Button {
                        selection.selectedCode = module.code
                    } label: {
                        HStack(spacing: 8) {
                            Text(module.displayCode)
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Image(systemName: module.symbolName).frame(width: 20)
                            Text(module.name)
                            Spacer(minLength: 4)
                            // 扩展能力角标：模块自身图标已经是拼图（如 #05）时不重复叠加。
                            if module.capabilities.contains(.browserExtension),
                               module.symbolName != "puzzlepiece.extension" {
                                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6).padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selection.selectedCode == module.code ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var detail: some View {
        if selection.selectedCode == appEntryCode {
            detailPane(code: "App", title: "应用设置",
                       summary: "",
                       symbol: "gearshape") {
                ToolboxGeneralSettingsView()
            }
        } else if let module = modules.first(where: { $0.code == selection.selectedCode }) {
            detailPane(code: module.displayCode, title: module.name,
                       summary: module.summary, symbol: module.symbolName) {
                capabilityPane(for: module)
            }
        } else {
            Text("没有可设置的模块")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 统一的详情区标题 + 内容布局。
    private func detailPane<Content: View>(code: String, title: String, summary: String,
                                           symbol: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // 头部三种元素统一用一种对齐方式（.center），且字号差距收敛，
            // 让视觉重心真正落在一条线上——不混用基线对齐、不靠大数字抢焦点。
            HStack(alignment: .center, spacing: 10) {
                Text(code)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(.title2, design: .monospaced).bold())
            }
            Divider()
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// App 层按能力决定右侧显示什么：浏览器扩展走统一引导，其余走模块自己的设置面板。
    @ViewBuilder
    private func capabilityPane(for module: ToolboxModule) -> some View {
        if module.capabilities.contains(.browserExtension), let spec = module.browserExtensionSpec {
            BrowserExtensionPane(spec: spec)
        } else if let settings = module.settingsSpec, let pane = settings.view() {
            pane
        } else {
            Text("没有可设置项")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 浏览器扩展能力的统一呈现。模块只提供 BrowserExtensionSpec，不写界面。
private struct BrowserExtensionPane: View {
    let spec: BrowserExtensionSpec

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            GroupBox("启用") {
                VStack(alignment: .leading, spacing: settingsCardInset) {
                    ForEach(Array(spec.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").foregroundStyle(.secondary)
                            Text(step)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(settingsCardInset)
            }

            GroupBox("扩展位置") {
                Text(spec.embeddedPath)
                    .font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(settingsCardInset)
            }
            Spacer()
        }
    }
}
