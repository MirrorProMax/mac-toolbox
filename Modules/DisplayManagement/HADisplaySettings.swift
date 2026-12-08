import SwiftUI
import AppKit

/// #02-3 接入 Home Assistant 的设置面板。MQTT 桥在 HADisplayBridge。
/// 命令行 swiftc 下 `@State` 宏插件不可用，统一用 ObservableObject。
private final class HADisplaySettingsState: ObservableObject {
    /// 映射列表行：在线显示器 + 配置过但当前不在线的显示器（名字取缓存）。
    struct DisplayRow {
        let stableKey: String
        let name: String
        let online: Bool
    }

    /// 亮度联动目标列表（在线屏在前，断开的灰显在后）。
    @Published var rows: [DisplayRow] = []
    /// 每台显示器的亮度映射下限（家庭 App 0 对应的实际亮度）。
    @Published var minLevels: [String: Int]
    /// 每台显示器的亮度映射上限（家庭 App 100 对应的实际亮度）。
    @Published var maxLevels: [String: Int]
    /// 每台显示器是否跟随家庭 App 亮度联动（新显示器默认 true）。
    @Published var follows: [String: Bool]
    @Published var bridgeState: String

    /// HA 里出现的设备名（编辑后防抖保存，保存即重发 Discovery）。
    @Published var deviceName: String
    private var nameSaveWork: DispatchWorkItem?

    private var screenObserver: NSObjectProtocol?

    init() {
        rows = []
        minLevels = [:]
        maxLevels = [:]
        follows = [:]
        deviceName = Preferences.haDeviceName
        bridgeState = HADisplayBridge.shared.stateText
        HADisplayBridge.shared.onStateTextChange = { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.bridgeState = HADisplayBridge.shared.stateText
            }
        }
        refresh()
        // 接拔显示器（合盖 / iPad Sidecar 连断）实时刷新列表，无需重开设置窗口。
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    /// 重新枚举显示器；已有键保留，新屏补默认值（勾选联动、0~100）。
    /// 配置过但当前不在线的屏（min/max/follow 任一字典里有键）继续显示，名字取缓存。
    func refresh() {
        let list = HADisplayBridge.brightnessTargets()
        for d in list {
            Preferences.setHADisplayName(d.name, for: d.stableKey)
            if minLevels[d.stableKey] == nil {
                minLevels[d.stableKey] = Preferences.haBrightnessMin(for: d.stableKey)
            }
            if maxLevels[d.stableKey] == nil {
                maxLevels[d.stableKey] = Preferences.haBrightnessMax(for: d.stableKey)
            }
            if follows[d.stableKey] == nil {
                follows[d.stableKey] = Preferences.haBrightnessFollow(for: d.stableKey)
            }
        }
        var rows = list.map { DisplayRow(stableKey: $0.stableKey, name: $0.name, online: true) }
        let online = Set(list.map(\.stableKey))
        // 离线行 = 配置过但当前不在线的屏。历史遗留的 `V-`（虚拟外接）/ `B-`（内建）
        // 键要滤掉：2026-12-09 起 #02 不再管理这些屏（只管理非 Apple 的外接显示器），
        // 旧配置留在存储里但不该再出现在界面上。
        let offlineRows = Preferences.haBrightnessConfiguredKeys().subtracting(online)
            .filter { !DisplayDevice.isLegacyUnmanagedKey($0) }
            .sorted()
            .filter { key in !rows.contains(where: { $0.stableKey == key }) }
            .map { DisplayRow(stableKey: $0, name: Preferences.haDisplayName(for: $0), online: false) }
        rows.append(contentsOf: offlineRows)
        self.rows = rows
    }

    func setMin(_ v: Int, for key: String) {
        let capped = min((maxLevels[key] ?? 100) - 1, min(100, max(-100, v)))
        minLevels[key] = capped
        Preferences.setHABrightnessMin(minLevels[key] ?? 0, for: key)
    }

    func setMax(_ v: Int, for key: String) {
        let floored = max((minLevels[key] ?? 0) + 1, min(100, max(1, v)))
        maxLevels[key] = min(100, floored)
        Preferences.setHABrightnessMax(maxLevels[key] ?? 100, for: key)
    }

    func setFollow(_ follow: Bool, for key: String) {
        follows[key] = follow
        Preferences.setHABrightnessFollow(follow, for: key)
    }

    /// 编辑设备名：停顿 0.6 秒才落盘并重发 Discovery，避免每个按键都重连 MQTT。
    func setDeviceName(_ name: String) {
        deviceName = name
        nameSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Preferences.setHADeviceName(self.deviceName)
        }
        nameSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}

struct HADisplaySettings: View {
    @AppStorage(Preferences.haEnabledKey) private var enabled = false
    @AppStorage(Preferences.haHostKey) private var host = ""
    @AppStorage(Preferences.haPortKey) private var port = 1883
    @AppStorage(Preferences.haUsernameKey) private var username = ""
    @AppStorage(Preferences.haPasswordKey) private var password = ""
    @AppStorage(Preferences.haKeepAwakeKey) private var keepAwake = true

    @ObservedObject private var state = HADisplaySettingsState()

    private let portFormatter = integerFormatter(min: 1, max: 65535)
    private let levelFormatter = integerFormatter(min: 0, max: 100)
    private let minLevelFormatter = integerFormatter(min: -100, max: 100)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用接入 Home Assistant", isOn: $enabled)
                .onChange(of: enabled) { _, _ in Preferences.notifyHAConfigChanged() }
                .help("连接 Home Assistant 后，家庭 App 可调亮度、音量并控制息屏。亮度联动所有显示器。")

            if enabled {
                GroupBox("MQTT Broker") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("地址").frame(width: 70, alignment: .leading)
                            TextField("homeassistant.local", text: $host)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: host) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        HStack {
                            Text("端口").frame(width: 70, alignment: .leading)
                            NumberRow("", value: $port, formatter: portFormatter,
                                      unit: "", help: "默认 1883。",
                                      fieldWidth: 80)
                                .onChange(of: port) { _, _ in Preferences.notifyHAConfigChanged() }
                        }
                        if port == 8123 {
                            Text("8123 是 Home Assistant 网页端口，MQTT 端口一般是 1883。")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        HStack {
                            Text("用户名").frame(width: 70, alignment: .leading)
                            TextField("Mosquitto broker 账号", text: $username)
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

                GroupBox("亮度映射") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("勾选的显示器跟随家庭 App 亮度。最低/最高 = 家庭滑条 0/100 对应的显示器亮度，中间等比线性。最低可为负，负值段直接落 0，如 -10 时家庭 0~9 都输出 0。")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(state.rows, id: \.stableKey) { row in
                            HStack(spacing: 8) {
                                Toggle("", isOn: Binding(
                                    get: { state.follows[row.stableKey] ?? true },
                                    set: { state.setFollow($0, for: row.stableKey) }))
                                    .labelsHidden()
                                    .help("勾选后跟随家庭 App 亮度联动。")
                                Text(row.online ? "\(row.name)（\(row.stableKey)）"
                                                : "\(row.name)（不在线）")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(row.online ? .primary : .secondary)
                                Spacer()
                                NumberRow("最低", value: Binding(
                                    get: { state.minLevels[row.stableKey] ?? 0 },
                                    set: { state.setMin($0, for: row.stableKey) }),
                                          formatter: minLevelFormatter,
                                          unit: "%",
                                          help: "家庭滑条 0 时的亮度，可为负（负值段直接落 0）。iPad 扩展屏建议 20 起。",
                                          fieldWidth: 55)
                                    .disabled(!(state.follows[row.stableKey] ?? true))
                                    .opacity((state.follows[row.stableKey] ?? true) ? 1 : 0.4)
                                NumberRow("最高", value: Binding(
                                    get: { state.maxLevels[row.stableKey] ?? 100 },
                                    set: { state.setMax($0, for: row.stableKey) }),
                                          formatter: levelFormatter,
                                          unit: "%",
                                          help: "家庭滑条 100 时的亮度。不想太亮就设低一些，如 80。",
                                          fieldWidth: 55)
                                    .disabled(!(state.follows[row.stableKey] ?? true))
                                    .opacity((state.follows[row.stableKey] ?? true) ? 1 : 0.4)
                            }
                        }
                        if state.rows.isEmpty {
                            Text("未检测到显示器。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(8)
                }

                GroupBox("其它") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("设备名称").frame(width: 70, alignment: .leading)
                            TextField("显示器", text: Binding(
                                get: { state.deviceName },
                                set: { state.setDeviceName($0) }))
                                .textFieldStyle(.roundedBorder)
                                .help("出现在 Home Assistant / 家庭 App 里的设备名，改完即生效。")
                        }
                        Toggle("阻止 Mac 睡眠", isOn: $keepAwake)
                            .onChange(of: keepAwake) { _, _ in Preferences.notifyHAConfigChanged() }
                            .help("息屏期间保持 Mac 唤醒，否则无法远程唤醒。")
                        Text("HA 侧安装 Mosquitto broker 并添加上面的账号，再用「HomeKit Bridge」集成勾选 light / switch 域，扫码加入家庭 App。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8)
                }
            }

            Spacer()
        }
    }
}
