import AppKit
import SwiftUI

/// #08 推出键锁屏。能力：菜单 + 设置 + 生命周期。
/// 后台 HID 监听由 `EjectKeyLock` 实现，本模块负责开关、菜单与设置入口。
final class EjectLockModule: ToolkitModule {
    let code = "08"
    let name = "推出键锁屏"
    let symbolName = "lock.circle"
    let summary = "长按外接键盘的推出键锁屏，时长默认 1 秒。"

    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let svc = EjectKeyLock.shared
        let hold = Preferences.ejectLockHoldMs
        let holdText = hold % 1000 == 0 ? "\(hold / 1000) 秒" : "\(hold) 毫秒"
        var items: [NSMenuItem] = [
            .info("推出键锁屏"),
            .info("长按 \(holdText) 锁屏"),
            .info("锁屏方式：\(svc.lockMethod)"),
        ]
        if !Preferences.ejectLockEnabled {
            items.append(.info("已关闭"))
            return items
        }
        items.append(.separator())
        items.append(.action("立即锁屏", target: self, action: #selector(lockNow)))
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
}

private struct EjectLockSettings: View {
    @AppStorage(Preferences.ejectLockEnabledKey) private var enabled = Preferences.ejectLockEnabledDefault
    @AppStorage(Preferences.ejectLockHoldKey) private var holdMs = Preferences.ejectLockHoldDefault
    private let msFormatter = integerFormatter(min: 200, max: 10000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用推出键锁屏", isOn: $enabled)
                .onChange(of: enabled) { _, value in Preferences.setEjectLockEnabled(value) }
                .help("开启后长按外接键盘的推出键即可锁屏。")

            GroupBox("长按设置") {
                VStack(alignment: .leading, spacing: 8) {
                    NumberRow("长按时长", value: $holdMs, formatter: msFormatter,
                              unit: "毫秒", help: "按住推出键达到此时长即锁屏。",
                              fieldWidth: 80)
                    Text("按住只锁一次，短按不锁。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("立即锁屏") { _ = EjectKeyLock.lockScreen() }
                }.padding(8)
            }

            GroupBox("锁屏方式") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(EjectKeyLock.shared.lockMethod)
                        .font(.callout)
                    Text("如无反应，请确认键盘已连接。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            Spacer()
        }
    }
}
