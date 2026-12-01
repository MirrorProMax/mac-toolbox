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
        var items: [NSMenuItem] = [
            .info("推出键锁屏 v1.0"),
            .info("推出键长按 \(Preferences.ejectLockHoldMs)ms 锁屏"),
            .info("锁屏方式: \(svc.lockMethod)"),
        ]
        if !Preferences.ejectLockEnabled {
            items.append(.info("当前已关闭，去设置里开启"))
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
                .help("开启后长按罗技 K380 等外接键盘的推出 / Eject 键即锁屏；关闭后推出键完全交给系统。")

            GroupBox("长按设置") {
                VStack(alignment: .leading, spacing: 8) {
                    NumberRow("长按时长", value: $holdMs, formatter: msFormatter,
                              unit: "毫秒", help: "按住推出键超过此时长即锁屏，默认 1000 毫秒（1 秒），范围 200~10000。",
                              fieldWidth: 80)
                    Text("按住不放只锁一次；短按（未达时长）松手不锁屏。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("立即锁屏") { _ = EjectKeyLock.lockScreen() }
                }.padding(8)
            }

            GroupBox("说明") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("锁屏方式: \(EjectKeyLock.shared.lockMethod)")
                        .font(.callout)
                    Text("推出键走 HID Consumer Control（0x0C:0xB8），不产生普通按键事件；首次使用如无反应，请确认键盘已连接。锁屏 API 为系统私有接口，动态查找，缺失时回退 ⌘⌃Q。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            Spacer()
        }
    }
}
