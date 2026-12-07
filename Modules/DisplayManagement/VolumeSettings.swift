import SwiftUI
import AppKit

/// #02-2 的设置面板（含 HomePod 自动切回）。底层 DDC / 按键 / 音频监听在 Core。
struct VolumeSettings: View {
    @AppStorage(Preferences.volumeEnabledKey) private var enabled = Preferences.volumeEnabledDefault
    @AppStorage(Preferences.volumeStepPercentKey) private var volumeStepPercent = Preferences.volumeStepPercentDefault
    private let stepFormatter = integerFormatter(min: 1, max: 50)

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

                    NumberRow("每次调整幅度", value: $volumeStepPercent,
                              formatter: stepFormatter, unit: "%",
                              help: "音量键每按一次调整的 DDC 满量程百分比（DDC 最小单位为 1%），默认 3%。")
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

            Spacer()
        }
    }
}
