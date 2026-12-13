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
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用亮度控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setBrightnessEnabled(value) }
                        .help("开启后用亮度键调节外接显示器。")

                    Toggle("显示亮度 OSD", isOn: $osdEnabled)
                        .onChange(of: osdEnabled) { _, value in Preferences.setBrightnessOSDEnabled(value) }
                        .help("调节亮度时在目标显示器上短暂显示目标亮度百分比，默认开启。")

                    NumberRow("每次调整幅度", value: $brightnessStepPercent,
                              formatter: stepFormatter, unit: "%",
                              help: "亮度键每按一次调整的显示器亮度百分比（DDC 满量程），默认 5%。")

                    Toggle("平滑变化", isOn: $smoothAnimation)
                        .help("亮度逐步平滑逼近目标亮度，而不是一步跳过去。")
                    if smoothAnimation {
                        NumberRow("步进间隔", value: $chaseStepIntervalMs,
                                  formatter: intervalFormatter, unit: "ms/1%",
                                  help: "平滑变化时每移动 1% 显示器亮度的间隔，越小越快越顺滑。速率按百分比归一：不同满量程（100/255/101…）的显示器走完时间一致，每 tick 移动 max/100 个 DDC 单位（至少 1）。1 ≈ 满量程 100ms 走完（最快）。实际速率受显示器 DDC 写入耗时限制，间隔小于写入耗时只能逼近物理上限。默认 30（满量程约 3 秒走完），改动后下一次亮度变化生效，用键盘亮度键实测即可。")
                    }
                }.padding(8)
            }

            Spacer()
        }
    }
}
