import SwiftUI
import AppKit

/// #02-5 接入 Home Assistant 的设置面板。MQTT 桥在 HADisplayBridge。
/// 命令行 swiftc 下 `@State` 宏插件不可用，统一用 ObservableObject。
private final class HADisplaySettingsState: ObservableObject {
    /// 亮度联动目标（DDC 屏 + iPad Sidecar 等虚拟屏）。
    @Published var displays: [DisplayDevice]
    /// 每台显示器的亮度映射下限（家庭 App 0 对应的实际亮度）。
    @Published var minLevels: [String: Int]
    /// 每台显示器是否跟随家庭 App 亮度联动（新显示器默认 true）。
    @Published var follows: [String: Bool]
    @Published var bridgeState: String

    init() {
        let list = HADisplayBridge.brightnessTargets()
        displays = list
        var mins: [String: Int] = [:]
        var followFlags: [String: Bool] = [:]
        for d in list {
            mins[d.stableKey] = Preferences.haBrightnessMin(for: d.stableKey)
            followFlags[d.stableKey] = Preferences.haBrightnessFollow(for: d.stableKey)
        }
        minLevels = mins
        follows = followFlags
        bridgeState = HADisplayBridge.shared.stateText
        HADisplayBridge.shared.onStateTextChange = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.bridgeState = HADisplayBridge.shared.stateText
            }
        }
    }

    func setMin(_ v: Int, for key: String) {
        minLevels[key] = min(100, max(0, v))
        Preferences.setHABrightnessMin(minLevels[key] ?? 0, for: key)
    }

    func setFollow(_ follow: Bool, for key: String) {
        follows[key] = follow
        Preferences.setHABrightnessFollow(follow, for: key)
    }
}

struct HADisplaySettings: View {
    @AppStorage(Preferences.haEnabledKey) private var enabled = false
    @AppStorage(Preferences.haHostKey) private var host = ""
    @AppStorage(Preferences.haPortKey) private var port = 1883
    @AppStorage(Preferences.haUsernameKey) private var username = ""
    @AppStorage(Preferences.haPasswordKey) private var password = ""
    @AppStorage(Preferences.haTargetDisplayKey) private var targetKey = ""
    @AppStorage(Preferences.haKeepAwakeKey) private var keepAwake = true

    @ObservedObject private var state = HADisplaySettingsState()

    private let portFormatter = integerFormatter(min: 1, max: 65535)
    private let minFormatter = integerFormatter(min: 0, max: 100)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用接入 Home Assistant", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Preferences.notifyHAConfigChanged() }
                .help("连接 Home Assistant 的 MQTT broker，自动注册亮度 / 音量两个滑条。亮度滑条联动所有显示器：家庭 App 0~100 对应每台显示器的「最小亮度~100」。配合 HA 的 HomeKit Bridge 集成即可在 Apple 家庭 App 与 Siri 控制。")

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
                        }
                        Text("状态：\(state.bridgeState)")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8)
                }

                GroupBox("亮度映射（家庭 App 0~100 → 各显示器实际亮度）") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("勾选 = 跟随家庭 App 亮度联动（新显示器默认勾选、映射 0~100）；取消勾选 = 该屏完全不跟随。勾选的显示器可设「最小亮度」：家庭调到 0 时，mi monitor 到 0、iPad 扩展屏到 20（示例）。调到 100 时全部到最亮。")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(state.displays, id: \.stableKey) { d in
                            HStack(spacing: 8) {
                                Toggle("", isOn: Binding(
                                    get: { state.follows[d.stableKey] ?? true },
                                    set: { state.setFollow($0, for: d.stableKey) }))
                                    .labelsHidden()
                                    .help("勾选后该显示器跟随家庭 App 亮度联动；取消勾选则完全不受家庭 App 调节影响。")
                                Text("\(d.name)（\(d.stableKey)）")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                NumberRow("", value: Binding(
                                    get: { state.minLevels[d.stableKey] ?? 0 },
                                    set: { state.setMin($0, for: d.stableKey) }),
                                          formatter: minFormatter,
                                          unit: "%",
                                          help: "家庭 App 滑条 0 对应这台显示器的实际亮度百分比。iPad 扩展屏建议 20 起（避免调到 0 时断连）。",
                                          fieldWidth: 60)
                                    .disabled(!(state.follows[d.stableKey] ?? true))
                                    .opacity((state.follows[d.stableKey] ?? true) ? 1 : 0.4)
                            }
                        }
                        if state.displays.isEmpty {
                            Text("未检测到外接显示器。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(8)
                }

                GroupBox("其它") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("音量目标显示器", selection: $targetKey) {
                            Text("第一台外接显示器").tag("")
                            ForEach(state.displays, id: \.stableKey) { d in
                                Text("\(d.name)（\(d.stableKey)）").tag(d.stableKey)
                            }
                        }
                        .onChange(of: targetKey) { _, _ in Preferences.notifyHAConfigChanged() }
                        .help("音量滑条只作用于这一台显示器；亮度滑条始终联动全部显示器。")
                        Toggle("阻止 Mac 睡眠", isOn: $keepAwake)
                            .onChange(of: keepAwake) { _, _ in Preferences.notifyHAConfigChanged() }
                            .help("息屏期间保持 Mac 唤醒，Home Assistant 的命令才能送达。关闭后显示器息屏且 Mac 睡眠时无法远程唤醒。")
                        Text("Home Assistant 侧：安装 Mosquitto broker 并在配置中添加本工具箱的账号；再用「HomeKit Bridge」集成勾选 light 域，扫码加入家庭 App。家庭 App 里说「把显示器亮度调到 0」= 所有显示器调到各自的最小亮度；手动息屏仍用菜单栏入口。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8)
                }
            }

            Spacer()
        }
    }
}
