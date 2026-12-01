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
                    .help("开启后菜单栏才显示「复位窗口」按钮；关闭时该按钮隐藏。")
            }

            Section {
                NumberRow("忽略复位的窗口面积", value: $ignoreResetArea,
                          formatter: areaFormatter, unit: "逻辑分辨率²",
                          help: "窗口宽×高不超过此值时，点复位图标对该窗口不生效。默认 240000；0 = 不启用。" + settingsUnitNote)
                IgnoredAppsSection(feature: .reset)
            } header: {
                Text("复位规则")
            } footer: {
                Text("列表中的 App 不参与复位；未列出的 App 仍按上面的面积规则跳过。")
            }

            Section("窗口布局") {
                Toggle("竖屏自适应", isOn: $portraitAdaptive)
                    .help("屏幕高 > 宽时优先：宽度取屏幕宽度、左右不预留；下方选项均不生效。")
                Picker("窄窗口模式", selection: $narrowWidthSourceRaw) {
                    Text("屏幕宽度的一半").tag(0)
                    Text("屏幕的高度").tag(1)
                }.pickerStyle(.segmented)
                NumberRow("最小宽度", value: $minimumWidth, formatter: pixelFormatter,
                          unit: "逻辑分辨率", help: "宽模式宽度下限，默认 1710，优先级高于左右预留。" + settingsUnitNote)
            }

            Section("台前调度") {
                Toggle("台前调度检测", isOn: $stageManagerDetect)
                    .help("开启：系统台前调度开启时左右预留；关闭：一律不预留。")
                NumberRow("左右预留", value: $margin, formatter: pixelFormatter,
                          unit: "逻辑分辨率", help: "宽模式左右各预留该值，默认 245。" + settingsUnitNote)
            }

            Section("窗口动画") {
                Toggle("平滑变化", isOn: $smoothAnimation)
                    .help("窗口移动与拉伸、#03 按键调节亮度都在设定时长内平滑完成；只改变到达方式，不影响布局与档位规则。")
                if smoothAnimation {
                    NumberRow("动画时长", value: $animationDurationMs, formatter: msFormatter,
                              unit: "毫秒", help: "默认 200，范围 16~60000。")
                }
            }
        }
        .formStyle(.grouped)
    }
}
