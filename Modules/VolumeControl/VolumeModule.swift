import AppKit
import SwiftUI

/// #07 音量控制。能力：菜单 + 设置 + 生命周期。
/// 底层 DDC / 按键 / 音频监听在 Core，本模块只负责音量这一条通道（含 HomePod 恢复）。
final class VolumeModule: ToolkitModule {
    let code = "07"
    let name = "音量控制"
    let symbolName = "speaker.wave.2"
    let summary = "用显示器 OSD 控制外接显示器音量与静音，HomePod 掉线后自动切回。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec {
        let svc = MediaLevelService.shared
        var items: [NSMenuItem] = [.info("音量控制 v1.0")]
        items.append(.info("当前输出: \(svc.currentOutputName)"))
        items.append(.info("HomePod 状态: \(svc.audioStatusText)"))
        items.append(.info(svc.volumeSummary()))
        if !svc.volumeOn {
            items.append(.info("当前已关闭，去设置里开启"))
            return items
        }
        items.append(.separator())
        items.append(.action("立即检查", target: svc, action: #selector(MediaLevelService.checkNow)))
        items.append(.action("立即切回 HomePod", target: svc, action: #selector(MediaLevelService.switchBackFromMenu)))
        items.append(.separator())
        items.append(.action("音量 +1 档", target: svc, action: #selector(MediaLevelService.volumeUp)))
        items.append(.action("音量 -1 档", target: svc, action: #selector(MediaLevelService.volumeDown)))
        items.append(.action("静音 / 恢复", target: svc, action: #selector(MediaLevelService.toggleMute)))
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
            Toggle("启用音量控制", isOn: $enabled)
                .onChange(of: enabled) { _, value in Preferences.setVolumeEnabled(value) }
                .help("开启后接管音量 / 静音键（F10~F12、K380 等）并启用 HomePod 自动切回；关闭后按键放行给系统。")

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("音量 +1") { MediaLevelService.shared.volumeUp() }
                    Button("音量 -1") { MediaLevelService.shared.volumeDown() }
                    Button("静音 / 恢复") { MediaLevelService.shared.toggleMute() }
                }.padding(8)
            }

            GroupBox("HomePod 自动切回") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(MediaLevelService.shared.audioStatusText)
                        .font(.callout)
                    HStack(spacing: 10) {
                        Button("立即检查") { MediaLevelService.shared.checkNow() }
                        Button("切回 HomePod") {
                            if !MediaLevelService.shared.switchBack() {
                                let alert = NSAlert()
                                alert.messageText = "HomePod 当前不可用"
                                alert.informativeText = "没有找到名称包含「HomePod」的音频输出设备。"
                                alert.addButton(withTitle: "知道了")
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
