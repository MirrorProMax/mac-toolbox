import AppKit
import SwiftUI

/// #04 音量控制。能力：菜单 + 设置 + 生命周期。
/// 底层 DDC / 按键 / 音频监听在 Core，本模块只负责音量这一条通道（含 HomePod 恢复）。
final class VolumeModule: ToolkitModule {
    let code = "04"
    let name = "音量控制"
    let symbolName = "speaker.wave.2"
    let summary = "用显示器 OSD 控制外接显示器音量与静音，HomePod 掉线后自动切回。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec {
        let svc = MediaLevelService.shared
        // 两个子功能各自成段：#04-1 音量控制、#04-2 HomePod 自动切回。
        var items: [NSMenuItem] = [.info("#04-1  音量控制")]
        items.append(.info("当前输出：\(svc.currentOutputName)"))
        items.append(.info(svc.volumeSummary()))
        if svc.volumeOn {
            items.append(.action("调高一档", target: svc, action: #selector(MediaLevelService.volumeUp)))
            items.append(.action("调低一档", target: svc, action: #selector(MediaLevelService.volumeDown)))
            items.append(.action("静音 / 恢复", target: svc, action: #selector(MediaLevelService.toggleMute)))
        } else {
            items.append(.info("已关闭"))
        }
        items.append(.separator())
        items.append(.info("#04-2  HomePod 自动切回"))
        items.append(.info(svc.audioStatusText))
        items.append(.action("检查音频输出", target: svc, action: #selector(MediaLevelService.checkNow)))
        items.append(.action("切回 HomePod", target: svc, action: #selector(MediaLevelService.switchBackFromMenu)))
        return items
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(VolumeSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { MediaLevelService.shared.start(brightnessAvailable: false, volumeAvailable: true) },
        stop: { MediaLevelService.shared.stop() }
    )
}

private struct VolumeSettings: View {
    @AppStorage(Preferences.volumeEnabledKey) private var enabled = Preferences.volumeEnabledDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("#04-1  音量控制") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用音量控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setVolumeEnabled(value) }
                        .help("开启后用音量键调节外接显示器。")

                    HStack(spacing: 10) {
                        Button("调高一档") { MediaLevelService.shared.volumeUp() }
                        Button("调低一档") { MediaLevelService.shared.volumeDown() }
                        Button("静音 / 恢复") { MediaLevelService.shared.toggleMute() }
                    }
                }.padding(8)
            }

            GroupBox("#04-2  HomePod 自动切回") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(MediaLevelService.shared.audioStatusText)
                        .font(.callout)
                    HStack(spacing: 10) {
                        Button("检查输出") { MediaLevelService.shared.checkNow() }
                        Button("切回 HomePod") {
                            if !MediaLevelService.shared.switchBack() {
                                let alert = NSAlert()
                                alert.messageText = "未找到 HomePod"
                                alert.informativeText = "没有名称含「HomePod」的音频输出设备。"
                                alert.addButton(withTitle: "关闭")
                                alert.runModal()
                            }
                        }
                    }
                }.padding(8)
            }

            PermissionStatusView()
            Spacer()
        }
    }
}
