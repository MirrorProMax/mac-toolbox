import AppKit
import SwiftUI
import AVKit

/// #07 解锁连 HomePod。能力：菜单 + 设置 + 生命周期。
/// 后台监听由 `HomePodConnectService` 实现，本模块负责开关、菜单与设置入口。
final class HomePodConnectModule: ToolboxModule {
    let code = "07"
    let name = "解锁连 HomePod"
    let symbolName = "hifispeaker.2"
    let summary = "系统解锁或唤醒后自动把音频输出切到 HomePod。"

    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let svc = HomePodConnectService.shared
        let target = Preferences.homepodConnectTargetName
        var items: [NSMenuItem] = [
            .info("解锁连 HomePod"),
            .info("当前输出：\(svc.currentOutputName)"),
            .info("解锁目标：\(target.isEmpty ? "任意 HomePod" : target)"),
        ]
        if Preferences.homepodAppTriggerEnabled {
            let apps = Preferences.homepodAppTriggerApps
            items.append(.info("App 触发：\(apps.isEmpty ? "未添加" : apps.map { $0.name }.joined(separator: "、"))"))
        }
        if !Preferences.homepodConnectOnUnlock {
            items.append(.info("已关闭"))
            return items
        }

        // 目标选择子菜单：列出当前全部可选输出源，勾选当前选定项。
        let parent = NSMenuItem(title: "解锁目标", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let any = NSMenuItem(title: "任意 HomePod（HomePod / AirPlay）", action: #selector(pickTarget(_:)), keyEquivalent: "")
        any.representedObject = ""
        any.state = target.isEmpty ? .on : .off
        any.target = self
        menu.addItem(any)
        for name in svc.availableSources() {
            let item = NSMenuItem(title: name, action: #selector(pickTarget(_:)), keyEquivalent: "")
            item.representedObject = name
            item.state = (name == target || (!target.isEmpty && name.contains(target))) ? .on : .off
            item.target = self
            menu.addItem(item)
        }
        parent.submenu = menu
        items.append(parent)

        items.append(.separator())
        items.append(.action("立即连上", target: self, action: #selector(connectNowFromMenu)))
        return items
    }

    @objc private func pickTarget(_ sender: NSMenuItem) {
        Preferences.setHomepodConnectTargetName(sender.representedObject as? String ?? "")
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(HomePodConnectSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { HomePodConnectService.shared.start() },
        stop: { HomePodConnectService.shared.stop() }
    )

    @objc private func connectNowFromMenu() {
        _ = HomePodConnectService.shared.connectNow()
    }
}

/// 系统级路由选择器（与控制中心同源）：始终能看到全部 AirPlay / HomePlay 设备，
/// 包括未被激活的——弥补「AirPlay 设备切走后从 CoreAudio 设备列表消失」的系统限制。
private struct SystemRoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView(frame: NSRect(x: 0, y: 0, width: 30, height: 24))
        return view
    }
    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}

/// 输出状态模型：命令行 swiftc 没有 SwiftUI 宏插件，`@State` 不可用，
/// 按项目约定改用 ObservableObject + @ObservedObject。
private final class OutputStatusModel: ObservableObject {
    @Published var outputName: String = HomePodConnectService.shared.currentOutputName
    /// 输出源候选列表（枚举自 CoreAudio，会随设备上下线变化）。
    @Published var homePods: [String] = HomePodConnectService.shared.availableSources()
    @Published var targetName: String = Preferences.homepodConnectTargetName
    /// 触发 App 列表。
    @Published var triggerApps: [Preferences.HomePodTriggerApp] = Preferences.homepodAppTriggerApps
    /// 「立即连上」的结果说明。
    @Published var lastAction: String = ""
    /// 当前运行的常规 App（去重，按名称排序），供添加选择器。
    @Published var runningApps: [(bundleID: String, name: String)] = OutputStatusModel.enumerateRunningApps()
    /// 添加选择器的当前选中项。
    @Published var selectedBundleID: String = ""

    static func enumerateRunningApps() -> [(bundleID: String, name: String)] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    func refresh() {
        outputName = HomePodConnectService.shared.currentOutputName
        homePods = HomePodConnectService.shared.availableSources()
        targetName = Preferences.homepodConnectTargetName
        triggerApps = Preferences.homepodAppTriggerApps
        runningApps = OutputStatusModel.enumerateRunningApps()
        if selectedBundleID.isEmpty || !runningApps.contains(where: { $0.bundleID == selectedBundleID }) {
            selectedBundleID = runningApps.first?.bundleID ?? ""
        }
    }
}

private struct HomePodConnectSettings: View {
    @AppStorage(Preferences.homepodConnectOnUnlockKey) private var enabled = Preferences.homepodConnectOnUnlockDefault
    @AppStorage(Preferences.homepodAppTriggerEnabledKey) private var appTriggerEnabled = Preferences.homepodAppTriggerEnabledDefault
    @ObservedObject private var status = OutputStatusModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("解锁后自动连上 HomePod", isOn: $enabled)
                .onChange(of: enabled) { _, value in
                    Preferences.setHomepodConnectOnUnlock(value)
                }
                .help("每次解锁或唤醒 Mac 后，自动把音频输出切到选定的 HomePod。")

            GroupBox("解锁目标") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("连接到", selection: $status.targetName) {
                        Text("任意 HomePod（HomePod / AirPlay）").tag("")
                        ForEach(status.homePods, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        // 选定的设备可能暂时不在线（列表里没有），保留该项避免选值丢失。
                        if !status.targetName.isEmpty && !status.homePods.contains(status.targetName) {
                            Text("\(status.targetName)（不在线）").tag(status.targetName)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .onChange(of: status.targetName) { _, value in
                        Preferences.setHomepodConnectTargetName(value)
                    }

                    HStack(spacing: 10) {
                        Button("刷新设备列表") { status.refresh() }
                        Text("列表为系统当前可见的全部输出源。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(8)
            }

            GroupBox("App 触发") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("前台切到以下 App 时，切到目标输出", isOn: $appTriggerEnabled)
                        .onChange(of: appTriggerEnabled) { _, value in
                            Preferences.setHomepodAppTriggerEnabled(value)
                        }
                        .help("例如把「音乐」加进来：一切到音乐 App，输出就自动切到目标 HomePod。")

                    if status.triggerApps.isEmpty {
                        Text("尚未添加 App。从下方选择当前运行的 App 添加。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(status.triggerApps, id: \.bundleID) { app in
                            HStack {
                                Text(app.name)
                                Spacer()
                                Button("移除") {
                                    var apps = Preferences.homepodAppTriggerApps
                                    apps.removeAll { $0.bundleID == app.bundleID }
                                    Preferences.setHomepodAppTriggerApps(apps)
                                    status.refresh()
                                }
                            }
                        }
                    }

                    if status.runningApps.isEmpty {
                        Text("没有可添加的运行中 App。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            Picker("添加", selection: $status.selectedBundleID) {
                                ForEach(status.runningApps, id: \.bundleID) { app in
                                    Text(app.name).tag(app.bundleID)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: 220)

                            Button("添加") {
                                var apps = Preferences.homepodAppTriggerApps
                                guard let running = status.runningApps.first(where: { $0.bundleID == status.selectedBundleID }),
                                      !apps.contains(where: { $0.bundleID == status.selectedBundleID }) else { return }
                                apps.append(Preferences.HomePodTriggerApp(bundleID: running.bundleID, name: running.name))
                                Preferences.setHomepodAppTriggerApps(apps)
                                status.refresh()
                            }
                        }
                    }

                    Text("匹配按 App 的 Bundle ID 进行，App 改名不受影响；只有列表里的 App 且未连上目标时才切换。切走 App 后不会自动切回，恢复仍由 #02-4 处理。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            GroupBox("状态") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("当前输出")
                        Spacer()
                        Text(status.outputName)
                            .foregroundStyle(HomePodConnectService.shared.isCurrentTarget ? .green : .secondary)
                    }
                    HStack(spacing: 10) {
                        Button("立即连上") {
                            status.lastAction = HomePodConnectService.shared.connectNowWithResult()
                            status.refresh()
                        }
                        if !status.lastAction.isEmpty {
                            Text(status.lastAction)
                                .font(.caption)
                                .foregroundStyle(status.lastAction.hasPrefix("已切换") ? .green : .orange)
                        }
                    }
                }.padding(8)
            }

            GroupBox("AirPlay 设备") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        SystemRoutePicker()
                        Text("点此图标选择 AirPlay / HomePod 目标")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("AirPlay 设备只在被使用时才出现在系统设备列表里，切走几秒后就会被 macOS 摘除（这是系统行为，公开 API 无法激活未连接的 AirPlay 目标）。上面的「立即连上」只能在目标在线时生效；目标不在线时用这个系统路由选择器重连——它和控制中心同源，始终能看到全部 AirPlay 设备。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            Text("解锁后 1~5 秒内重试切换，等 AirPlay 设备出现在系统设备列表；已连上目标时不重复切换。与 #02-4 的「掉线自动切回」互不冲突：解锁时本功能强制接管，其余时刻仍由 #02-4 按恢复语义处理。")
                .font(.caption).foregroundStyle(.secondary)

            Spacer()
        }
        .onAppear { status.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxHomePodConnectDidChange)) { _ in
            status.refresh()
        }
    }
}
