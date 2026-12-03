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
        var items: [NSMenuItem] = [
            .info("解锁连 HomePod"),
            .info("当前输出：\(svc.currentOutputName)"),
        ]
        if !Preferences.homepodConnectOnUnlock {
            items.append(.info("已关闭"))
            return items
        }
        items.append(.separator())
        items.append(.action("立即连上 HomePod", target: self, action: #selector(connectNowFromMenu)))
        return items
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

    func refresh() {
        outputName = HomePodConnectService.shared.currentOutputName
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
                .help("每次解锁或唤醒 Mac 后，自动把音频输出切到 HomePod。")

            GroupBox("状态") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("当前输出")
                        Spacer()
                        Text(status.outputName)
                            .foregroundStyle(HomePodConnectService.shared.isCurrentTarget ? .green : .secondary)
                    }
                    HStack(spacing: 10) {
                        Button("立即连上 HomePod") {
                            _ = HomePodConnectService.shared.connectNow()
                            status.refresh()
                        }
                        Button("刷新状态") {
                            status.refresh()
                        }
                    }
                }.padding(8)
            }

            Text("解锁后 1~5 秒内重试切换，等 AirPlay 设备出现在系统设备列表；已是 HomePod 时不重复切换。与 #02-4 的「掉线自动切回」互不冲突：解锁时本功能强制接管，其余时刻仍由 #02-4 按恢复语义处理。")
                .font(.caption).foregroundStyle(.secondary)

            Spacer()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxHomePodConnectDidChange)) { _ in
            status.refresh()
        }
    }
}
