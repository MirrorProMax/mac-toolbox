import AppKit
import SwiftUI

/// #05 显示器接入。能力：菜单 + 设置 + 生命周期。
/// MQTT 桥、Discovery 注册、命令执行由 `HADisplayBridge` 实现。
final class HAIntegrationModule: ToolkitModule {
    let code = "05"
    let name = "显示器接入"
    let symbolName = "display"
    let summary = "接入 Home Assistant（MQTT），经家庭桥进 Apple 家庭 App：亮度（含睡眠/唤醒）/ 音量。"

    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        var items: [NSMenuItem] = [
            .info("显示器接入"),
            .info(HADisplayBridge.shared.stateText),
        ]
        guard Preferences.haEnabled else {
            items.append(.info("已关闭"))
            return items
        }
        items.append(.separator())
        items.append(.action("立即唤醒显示器", target: self, action: #selector(wake)))
        items.append(.action("让显示器息屏", target: self, action: #selector(sleep)))
        return items
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(HADisplaySettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { HADisplayBridge.shared.start() },
        stop: { HADisplayBridge.shared.stop() }
    )

    @objc private func wake() {
        HADisplayBridge.shared.wakeNow()
    }

    @objc private func sleep() {
        HADisplayBridge.shared.sleepNow()
    }
}

/// 设置面板状态。命令行 swiftc 下 `@State` 宏插件不可用，统一用 ObservableObject。
private final class HADisplaySettingsState: ObservableObject {
    @Published var displays: [DisplayDevice]
    @Published var bridgeState: String

    init() {
        displays = DDCController.shared.externalDisplays()
        bridgeState = HADisplayBridge.shared.stateText
        HADisplayBridge.shared.onStateTextChange = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.bridgeState = HADisplayBridge.shared.stateText
            }
        }
    }
}

private struct HADisplaySettings: View {
    @AppStorage(Preferences.haEnabledKey) private var enabled = false
    @AppStorage(Preferences.haHostKey) private var host = ""
    @AppStorage(Preferences.haPortKey) private var port = 1883
    @AppStorage(Preferences.haUsernameKey) private var username = ""
    @AppStorage(Preferences.haPasswordKey) private var password = ""
    @AppStorage(Preferences.haTargetDisplayKey) private var targetKey = ""
    @AppStorage(Preferences.haKeepAwakeKey) private var keepAwake = true

    @ObservedObject private var state = HADisplaySettingsState()

    private let portFormatter = integerFormatter(min: 1, max: 65535)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用显示器接入", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Preferences.notifyHAConfigChanged() }
                .help("连接 Home Assistant 的 MQTT broker，自动注册亮度 / 音量两个滑条。睡眠唤醒已并入亮度滑条：调到 0 = 息屏；从 0 调到 1~100 = 唤醒一次；非零之间只调光。配合 HA 的 HomeKit Bridge 集成即可在 Apple 家庭 App 与 Siri 控制。")

            if enabled {
                GroupBox("MQTT Broker") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("地址").frame(width: 70, alignment: .leading)
                            TextField("homeassistant.local（不要带 http:// 和端口）", text: $host)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: host) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        HStack {
                            Text("端口").frame(width: 70, alignment: .leading)
                            NumberRow("", value: $port, formatter: portFormatter,
                                      unit: "", help: "MQTT broker 端口，默认 1883。8123 是 HA 网页端口，不能填这里。",
                                      fieldWidth: 80)
                                .onChange(of: port) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        if port == 8123 {
                            Text("8123 是 Home Assistant 网页端口；MQTT broker 通常是 1883。请先安装 Mosquitto broker 加载项，再把端口改成 1883。")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        HStack {
                            Text("用户名").frame(width: 70, alignment: .leading)
                            TextField("Mosquitto broker 里创建的账号", text: $username)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: username) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        HStack {
                            Text("密码").frame(width: 70, alignment: .leading)
                            SecureField("", text: $password)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: password) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        Text("状态：\(state.bridgeState)")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8)
                }

                GroupBox("控制对象") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("目标显示器", selection: $targetKey) {
                            Text("第一台外接显示器").tag("")
                            ForEach(state.displays, id: \.stableKey) { d in
                                Text("\(d.name)（\(d.stableKey)）").tag(d.stableKey)
                            }
                        }
                        .onChange(of: targetKey) { _, _ in Preferences.notifyHAConfigChanged() }
                        Toggle("阻止 Mac 睡眠", isOn: $keepAwake)
                            .onChange(of: keepAwake) { _, _ in Preferences.notifyHAConfigChanged() }
                            .help("息屏期间保持 Mac 唤醒，Home Assistant 的命令才能送达。关闭后显示器息屏且 Mac 睡眠时无法远程唤醒。")
                        Text("Home Assistant 侧：安装 Mosquitto broker 并在配置中添加本工具箱的账号；再用「HomeKit Bridge」集成勾选 light 域，扫码加入家庭 App。之后对 HomePod 说「把显示器亮度调到 0」息屏，说「调到 50」唤醒并调光。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8)
                }
            }

            Spacer()
        }
    }
}
