import AppKit
import SwiftUI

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
        if !Preferences.homepodConnectOnUnlock {
            items.append(.info("已关闭"))
            return items
        }

        // 目标选择子菜单：勾选当前选定项。
        let parent = NSMenuItem(title: "解锁目标", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let any = NSMenuItem(title: "任意 HomePod", action: #selector(pickTarget(_:)), keyEquivalent: "")
        any.representedObject = ""
        any.state = target.isEmpty ? .on : .off
        any.target = self
        menu.addItem(any)
        for name in svc.availableHomePods() {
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

/// 输出状态模型：命令行 swiftc 没有 SwiftUI 宏插件，`@State` 不可用，
/// 按项目约定改用 ObservableObject + @ObservedObject。
private final class OutputStatusModel: ObservableObject {
    @Published var outputName: String = HomePodConnectService.shared.currentOutputName
    /// HomePod 候选列表（枚举自 CoreAudio，会随 AirPlay 上下线变化）。
    @Published var homePods: [String] = HomePodConnectService.shared.availableHomePods()
    @Published var targetName: String = Preferences.homepodConnectTargetName

    func refresh() {
        outputName = HomePodConnectService.shared.currentOutputName
        homePods = HomePodConnectService.shared.availableHomePods()
        targetName = Preferences.homepodConnectTargetName
    }
}

private struct HomePodConnectSettings: View {
    @AppStorage(Preferences.homepodConnectOnUnlockKey) private var enabled = Preferences.homepodConnectOnUnlockDefault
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
                        Text("任意 HomePod").tag("")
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
                        Text("设备列表来自系统当前可见的 AirPlay 设备。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
                            _ = HomePodConnectService.shared.connectNow()
                            status.refresh()
                        }
                    }
                }.padding(8)
            }

            Text("解锁后 1~5 秒内重试切换，等 AirPlay 设备出现在系统设备列表；已连上目标时不重复切换。选定设备不在线时回退到其它 HomePod。与 #02-4 的「掉线自动切回」互不冲突：解锁时本功能强制接管，其余时刻仍由 #02-4 按恢复语义处理。")
                .font(.caption).foregroundStyle(.secondary)

            Spacer()
        }
        .onAppear { status.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxHomePodConnectDidChange)) { _ in
            status.refresh()
        }
    }
}
