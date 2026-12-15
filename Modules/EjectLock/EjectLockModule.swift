import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// #06 推出键自定义。能力：菜单 + 设置 + 生命周期。
/// 后台 HID 监听由 `EjectKeyLock` 实现，本模块负责开关、动作配置、菜单与设置入口。
final class EjectLockModule: ToolboxModule {
    let code = "06"
    let name = "推出键自定义"
    let symbolName = "lock.circle"
    let summary = ""

    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let ms = Preferences.ejectLockHoldMs
        let holdText = ms % 1000 == 0 ? "\(ms / 1000) 秒" : "\(ms) 毫秒"
        let launchApp = Preferences.ejectActionMode == Preferences.ejectActionLaunchApp
        let actionText = launchApp
            ? "单击打开 \((Preferences.ejectLaunchAppPath as NSString).lastPathComponent)"
            : "长按 \(holdText) 锁屏"
        var items: [NSMenuItem] = [
            .info("推出键自定义"),
            .info(actionText),
        ]
        if !Preferences.ejectLockEnabled {
            items.append(.info("已关闭"))
            return items
        }
        items.append(.separator())
        if launchApp {
            items.append(.action("立即打开应用", target: self, action: #selector(openAppNow)))
        } else {
            items.append(.action("立即锁屏", target: self, action: #selector(lockNow)))
        }
        return items
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(EjectLockSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { EjectKeyLock.shared.start() },
        stop: { EjectKeyLock.shared.stop() }
    )

    @objc private func lockNow() {
        _ = EjectKeyLock.lockScreen()
    }

    @objc private func openAppNow() {
        EjectKeyLock.launchApp()
    }
}

private struct EjectLockSettings: View {
    @AppStorage(Preferences.ejectLockEnabledKey) private var enabled = Preferences.ejectLockEnabledDefault
    @AppStorage(Preferences.ejectActionModeKey) private var mode = Preferences.ejectActionModeDefault
    @AppStorage(Preferences.ejectLaunchAppPathKey) private var appPath = Preferences.ejectLaunchAppPathDefault
    @AppStorage(Preferences.ejectLockHoldKey) private var holdMs = Preferences.ejectLockHoldDefault
    private let msFormatter = integerFormatter(min: 200, max: 10000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用", isOn: $enabled)
                .onChange(of: enabled) { _, value in Preferences.setEjectLockEnabled(value) }

            GroupBox {
                VStack(alignment: .leading, spacing: settingsCardInset) {
                    // 用 Menu 而非 Picker：Picker 即使空 label 也会预留 label 列，
                    // 导致按钮比下面文字右移一截、左边缘不齐；Menu 无 label 列，左边缘与内容一致。
                    Menu {
                        Button("长按锁定") { mode = Preferences.ejectActionLock }
                        Button("单击打开应用") { mode = Preferences.ejectActionLaunchApp }
                    } label: {
                        Text(mode == Preferences.ejectActionLaunchApp ? "单击打开应用" : "长按锁定")
                    }
                    if mode == Preferences.ejectActionLock {
                        NumberRow("长按时长", value: $holdMs, formatter: msFormatter,
                                  unit: "毫秒", help: "", fieldWidth: 80)
                    } else {
                        HStack {
                            Text((appPath as NSString).lastPathComponent)
                                .lineLimit(1)
                            Spacer()
                            Button("选择应用…") { chooseApp() }
                        }
                    }
                }.padding(settingsCardInset)
            }

            Spacer()
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.begin { reply in
            guard reply == .OK, let url = panel.url else { return }
            appPath = url.path
        }
    }
}
