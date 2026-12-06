import SwiftUI
import AppKit

/// #02-1 亮度控制的设置面板。底层 DDC / 按键逻辑在 Core（`MediaLevelService` / `NativeLevel`）。
struct BrightnessSettings: View {
    @AppStorage(Preferences.brightnessEnabledKey) private var enabled = Preferences.brightnessEnabledDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.chaseStepIntervalMsKey) private var chaseStepIntervalMs = Preferences.chaseStepIntervalMsDefault

    private let intervalFormatter = integerFormatter(min: 1, max: 1000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("亮度控制") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用亮度控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setBrightnessEnabled(value) }
                        .help("开启后用亮度键调节外接显示器。")

                    HStack(spacing: 10) {
                        Button("调亮一档") { MediaLevelService.shared.brightnessUp() }
                        Button("调暗一档") { MediaLevelService.shared.brightnessDown() }
                    }

                    Toggle("平滑变化", isOn: $smoothAnimation)
                        .help("亮度逐档平滑逼近目标档位。")
                    if smoothAnimation {
                        NumberRow("步进间隔", value: $chaseStepIntervalMs,
                                  formatter: intervalFormatter, unit: "ms/单位",
                                  help: "平滑变化时每移动 1 个 DDC 最小单位的间隔，越小越快越顺滑。DDC 最小单位 = 显示器满量程的 1/max（常见 1/100），已是最细粒度；1 ≈ 1 毫秒一个单位（最快）。实际速率受显示器 DDC 写入耗时限制，间隔小于写入耗时只能逼近物理上限。默认 20，改动后下一次亮度变化生效，可边调边用上方按钮实测。")
                    }
                }.padding(8)
            }

            Spacer()
        }
    }
}
