import SwiftUI
import AppKit

/// #02-3 / #02-4 的设置面板。底层 DDC / 按键 / 音频监听在 Core。
struct VolumeSettings: View {
    @AppStorage(Preferences.volumeEnabledKey) private var enabled = Preferences.volumeEnabledDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("音量控制") {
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

            GroupBox("HomePod 自动切回") {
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
