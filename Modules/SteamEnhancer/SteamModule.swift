import AppKit
import SwiftUI

/// #09 Steam增强。能力：菜单 + 设置 + 生命周期。
final class SteamModule: ToolboxModule {
    let code = "09"
    let name = "Steam增强"
    let symbolName = "gamecontroller"
    let summary = ""

    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        return [
            .toggle("失焦自动最小化", isOn: SteamPreferences.autoMinimizeEnabled,
                    target: self, action: #selector(toggleAutoMinimize)),
        ]
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(SteamSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { SteamAutoMinimize.shared.setEnabled(SteamPreferences.autoMinimizeEnabled) },
        stop: { SteamAutoMinimize.shared.setEnabled(false) }
    )

    @objc private func toggleAutoMinimize() {
        SteamPreferences.setAutoMinimizeEnabled(!SteamPreferences.autoMinimizeEnabled)
    }
}

private struct SteamSettings: View {
    @AppStorage(SteamPreferences.autoMinimizeKey) private var enabled = SteamPreferences.autoMinimizeDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用", isOn: $enabled)
                .onChange(of: enabled) { _, value in
                    SteamAutoMinimize.shared.setEnabled(value)
                }
            Spacer()
        }
    }
}
