import SwiftUI
import AppKit

/// #02-2 的设置面板。底层 DDC / 按键在 Core。
struct VolumeSettings: View {
    @AppStorage(Preferences.volumeEnabledKey) private var enabled = Preferences.volumeEnabledDefault
    @AppStorage(Preferences.volumeOSDEnabledKey) private var osdEnabled = Preferences.volumeOSDEnabledDefault
    @AppStorage(Preferences.volumeStepPercentKey) private var volumeStepPercent = Preferences.volumeStepPercentDefault
    private let stepFormatter = integerFormatter(min: 1, max: 50)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("音量控制") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用音量控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setVolumeEnabled(value) }
                        .help("开启后用音量键调节外接显示器。")

                    Toggle("显示音量 OSD", isOn: $osdEnabled)
                        .onChange(of: osdEnabled) { _, value in Preferences.setVolumeOSDEnabled(value) }
                        .help("调节音量时在目标显示器上短暂显示实际音量百分比，默认开启。")

                    NumberRow("每次调整幅度", value: $volumeStepPercent,
                              formatter: stepFormatter, unit: "%",
                              help: "音量键每按一次调整的 DDC 满量程百分比（DDC 最小单位为 1%），默认 1%。")
                }.padding(8)
            }

            Spacer()
        }
    }
}
