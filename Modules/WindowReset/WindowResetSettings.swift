import SwiftUI
import AppKit

/// 01 复位窗口的设置面板。只保留与该功能相关的项。
struct WindowResetSettings: View {
    private let areaFormatter = integerFormatter(min: 0, max: 100_000_000)
    private let pixelFormatter = integerFormatter(min: 0, max: 10000)
    private let msFormatter = integerFormatter(min: 16, max: 60000)

    @AppStorage(Preferences.windowResetKey) private var windowReset = Preferences.windowResetDefault
    @AppStorage(Preferences.ignoreResetAreaKey) private var ignoreResetArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.portraitAdaptiveKey) private var portraitAdaptive = false
    @AppStorage(Preferences.narrowWidthSourceKey) private var narrowWidthSourceRaw = 0
    @AppStorage(Preferences.minimumWidthKey) private var minimumWidth = Preferences.minimumWidthDefault
    @AppStorage(Preferences.stageManagerDetectKey) private var stageManagerDetect = Preferences.stageManagerDetectDefault
    @AppStorage(Preferences.marginKey) private var margin = Preferences.marginDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationDurationKey) private var animationDurationMs = Preferences.animationDurationMsDefault

    var body: some View {
        Form {
            Section("开关") {
                Toggle("复位窗口", isOn: $windowReset)
                    .help("开启后在菜单栏显示复位按钮。")
            }

            Section {
                NumberRow("忽略复位的窗口面积", value: $ignoreResetArea,
                          formatter: areaFormatter, unit: "pt²",
                          help: "小于此面积的窗口不复位。0 = 不限制。" + settingsUnitNote)
                IgnoredAppsSection(feature: .reset)
            } header: {
                Text("复位规则")
            }

            Section("窗口布局") {
                Toggle("竖屏自适应", isOn: $portraitAdaptive)
                    .help("竖屏时占满屏宽，忽略下面的宽度设置。")
                Picker("窄窗口模式", selection: $narrowWidthSourceRaw) {
                    Text("屏幕宽度的一半").tag(0)
                    Text("屏幕的高度").tag(1)
                }.pickerStyle(.segmented)
                NumberRow("最小宽度", value: $minimumWidth, formatter: pixelFormatter,
                          unit: "pt", help: "宽度下限，优先于左右预留。" + settingsUnitNote)
            }

            Section("台前调度") {
                Toggle("台前调度检测", isOn: $stageManagerDetect)
                    .help("系统开启台前调度时，左右留出空白。")
                NumberRow("左右预留", value: $margin, formatter: pixelFormatter,
                          unit: "pt", help: "左右各留出该宽度。" + settingsUnitNote)
            }

            Section("窗口动画") {
                Toggle("平滑变化", isOn: $smoothAnimation)
                    .help("窗口和亮度调节平滑过渡。")
                if smoothAnimation {
                    NumberRow("动画时长", value: $animationDurationMs, formatter: msFormatter,
                              unit: "毫秒", help: "默认 200，范围 16~60000。")
                }
            }
        }
        .formStyle(.grouped)
    }
}
