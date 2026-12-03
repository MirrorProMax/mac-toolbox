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
    /// App 触发列表的选中项（List 单选）。
    @Published var selectedTriggerID: String?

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
        // 选中的触发 App 被移除后清掉选中态。
        if let id = selectedTriggerID, !triggerApps.contains(where: { $0.bundleID == id }) {
            selectedTriggerID = nil
        }
    }

    /// 添加触发 App（＋菜单选择）。
    func addTriggerApp(bundleID: String) {
        var apps = Preferences.homepodAppTriggerApps
        guard let running = runningApps.first(where: { $0.bundleID == bundleID }),
              !apps.contains(where: { $0.bundleID == bundleID }) else { return }
        apps.append(Preferences.HomePodTriggerApp(bundleID: running.bundleID, name: running.name))
        Preferences.setHomepodAppTriggerApps(apps)
        selectedTriggerID = bundleID
        refresh()
    }

    /// 移除选中的触发 App（－按钮）。
    func removeSelectedTriggerApp() {
        guard let id = selectedTriggerID else { return }
        var apps = Preferences.homepodAppTriggerApps
        apps.removeAll { $0.bundleID == id }
        Preferences.setHomepodAppTriggerApps(apps)
        selectedTriggerID = nil
        refresh()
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
                        Text("系统当前可见的全部输出源。")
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

                    List(selection: $status.selectedTriggerID) {
                        ForEach(status.triggerApps, id: \.bundleID) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(minHeight: 96)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                    .disabled(!appTriggerEnabled)
                    .opacity(appTriggerEnabled ? 1 : 0.4)

                    if status.triggerApps.isEmpty && appTriggerEnabled {
                        Text("还没有添加 App")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    // 标准偏好设置样式：底部固定 ＋ / － 按钮。
                    HStack(spacing: 8) {
                        Button {
                            status.removeSelectedTriggerApp()
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 18, height: 18)
                        }
                        .disabled(!appTriggerEnabled || status.selectedTriggerID == nil)
                        .help("移除选中的 App")

                        Menu {
                            if status.runningApps.isEmpty {
                                Text("没有可添加的 App")
                            } else {
                                ForEach(status.runningApps, id: \.bundleID) { app in
                                    Button(app.name) {
                                        status.addTriggerApp(bundleID: app.bundleID)
                                    }
                                    .disabled(status.triggerApps.contains(where: { $0.bundleID == app.bundleID }))
                                }
                            }
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 18, height: 18)
                        }
                        .disabled(!appTriggerEnabled || status.runningApps.isEmpty)
                        .help("从当前运行的 App 中添加")

                        Spacer()

                        Text("App 改名不影响匹配；切走 App 后不会自动切回。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .disabled(!appTriggerEnabled)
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
                        Text("选择 AirPlay / HomePod 输出")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("「立即连上」只在目标在线时有效。目标不在线时用上面的路由选择器重连，它始终能看到全部 AirPlay 设备。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }

            Text("解锁后自动重试几次直到连上；已连上时不重复切换。")
                .font(.caption).foregroundStyle(.secondary)

            Spacer()
        }
        .onAppear { status.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxHomePodConnectDidChange)) { _ in
            status.refresh()
        }
    }
}
