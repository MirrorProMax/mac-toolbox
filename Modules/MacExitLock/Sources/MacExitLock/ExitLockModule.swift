import AppKit
import SwiftUI

/// 05 退出锁模块。能力：菜单 + 设置 + 生命周期。
final class ExitLockModule: ToolkitModule {
    let code = "06"
    let name = "退出锁"
    let symbolName = "lock"
    let summary = "长按 ⌘Q 才退出，防止误操作。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec { ExitLockService.shared.menuItems() }
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(ExitLockSettings()) }
    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { ExitLockService.shared.start() },
        stop: { ExitLockService.shared.stop() }
    )
}

/// 设置面板状态。命令行 swiftc 下 `@State` 宏插件不可用，统一用 ObservableObject。
private final class ExitLockSettingsState: ObservableObject {
    private let settings = Settings()
    @Published var enabled: Bool
    @Published var duration: Double
    @Published var excluded: [String]

    init() {
        enabled = settings.enabled
        duration = settings.holdDuration
        excluded = settings.excludedApps
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        settings.enabled = value
        ExitLockService.shared.reevaluateTapState()
    }

    func setDuration(_ value: Double) {
        duration = value
        settings.holdDuration = value
    }

    func add(_ bid: String) {
        guard !excluded.contains(bid) else { return }
        excluded.append(bid)
        settings.excludedApps = excluded
        ExitLockService.shared.reevaluateTapState()
    }

    func remove(_ bid: String) {
        excluded.removeAll { $0 == bid }
        settings.excludedApps = excluded
        ExitLockService.shared.reevaluateTapState()
    }

    func addCurrent() {
        guard let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              bid != Bundle.main.bundleIdentifier else { return }
        add(bid)
    }

    func addOther() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择要加入例外的 App"
        if panel.runModal() == .OK,
           let url = panel.url,
           let bid = Bundle(url: url)?.bundleIdentifier {
            add(bid)
        }
    }
}

/// 05 的设置面板：直接渲染在总设置窗口里，不再另开独立窗口。
/// 登录自启属于 App 层，这里只放模块自己的开关、时长与排除列表。
private struct ExitLockSettings: View {
    @ObservedObject private var state = ExitLockSettingsState()

    var body: some View {
        Form {
            Section("开关") {
                Toggle("退出确认", isOn: Binding(
                    get: { state.enabled },
                    set: { state.setEnabled($0) }
                ))
                .help("关闭后按 ⌘Q 立即退出。")
            }

            Section("确认方式") {
                Picker("长按时长", selection: Binding(
                    get: { state.duration },
                    set: { state.setDuration($0) }
                )) {
                    ForEach(Settings.allowedDurations, id: \.self) { value in
                        Text(String(format: "%.2f 秒", value)).tag(value)
                    }
                }
                .help("按住 ⌘Q 达到此时长才退出。")
            }

            Section {
                ForEach(state.excluded, id: \.self) { bid in
                    HStack(spacing: 8) {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                .resizable().frame(width: 18, height: 18)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ExitLockService.shared.displayName(for: bid))
                            Text(bid).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button(role: .destructive) { state.remove(bid) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("移除后恢复保护")
                    }
                }
                HStack(spacing: 10) {
                    Button("加入当前 App") { state.addCurrent() }
                    Button("加入其他 App…") { state.addOther() }
                }
            } header: {
                Text("例外 App")
            } footer: {
                Text("这些 App 在前台时不拦截 ⌘Q。")
            }

            Section("诊断") {
                Button("打开诊断日志") { ExitLockService.shared.showDiagnosticLog() }
            }

            PermissionStatusView()
        }
        .formStyle(.grouped)
    }
}
