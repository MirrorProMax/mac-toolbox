import SwiftUI
import AppKit

/// #02-1 亮度控制的设置面板。底层 DDC / 按键逻辑在 Core（`MediaLevelService` / `NativeLevel`）。
struct BrightnessSettings: View {
    @AppStorage(Preferences.brightnessEnabledKey) private var enabled = Preferences.brightnessEnabledDefault
    @AppStorage(Preferences.brightnessOSDEnabledKey) private var osdEnabled = Preferences.brightnessOSDEnabledDefault
    @AppStorage(Preferences.brightnessStepPercentKey) private var brightnessStepPercent = Preferences.brightnessStepPercentDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.chaseStepIntervalMsKey) private var chaseStepIntervalMs = Preferences.chaseStepIntervalMsDefault

    private let stepFormatter = integerFormatter(min: 1, max: 50)
    private let intervalFormatter = integerFormatter(min: 1, max: 1000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("亮度控制") {
                VStack(alignment: .leading, spacing: settingsCardInset) {
                    Toggle("启用亮度控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setBrightnessEnabled(value) }

                    Toggle("显示亮度 OSD", isOn: $osdEnabled)
                        .onChange(of: osdEnabled) { _, value in Preferences.setBrightnessOSDEnabled(value) }

                    NumberRow("每次调整幅度", value: $brightnessStepPercent,
                              formatter: stepFormatter, unit: "%",
                              help: "")

                    Toggle("平滑变化", isOn: $smoothAnimation)
                    if smoothAnimation {
                        NumberRow("步进间隔", value: $chaseStepIntervalMs,
                                  formatter: intervalFormatter, unit: "ms/1%",
                                  help: "")
                    }
                }.padding(settingsCardInset)
            }

            Spacer()
        }
    }
}
