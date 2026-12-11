import SwiftUI
import AppKit

/// 02 复位窗口的设置面板。只保留与该功能相关的项。
struct WindowResetSettings: View {
    private let areaFormatter = integerFormatter(min: 0, max: 100_000_000)
    private let sizeFormatter = integerFormatter(min: 0, max: 10000)
    private let stepFormatter = integerFormatter(min: 0, max: 100)

    @AppStorage(Preferences.windowResetKey) private var windowReset = Preferences.windowResetDefault
    @AppStorage(Preferences.ignoreResetAreaKey) private var ignoreResetArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.portraitAdaptiveKey) private var portraitAdaptive = false
    @AppStorage(Preferences.narrowWidthSourceKey) private var narrowWidthSourceRaw = 0
    @AppStorage(Preferences.minimumWidthKey) private var minimumWidth = Preferences.minimumWidthDefault
    @AppStorage(Preferences.stageManagerDetectKey) private var stageManagerDetect = Preferences.stageManagerDetectDefault
    @AppStorage(Preferences.marginKey) private var margin = Preferences.marginDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationStepPtKey) private var animationStepPt = Preferences.animationStepPtDefault
    @AppStorage(Preferences.reopenRealignKey) private var reopenRealign = Preferences.reopenRealignDefault

    var body: some View {
        Form {
            Section("开关") {
                Toggle("复位窗口", isOn: $windowReset)
                    .help("开启后在菜单栏显示复位按钮。")
                Toggle("激活窗口时对齐记忆布局", isOn: Binding(
                    get: { reopenRealign },
                    set: { v in
                        reopenRealign = v
                        Preferences.setReopenRealign(v)
                        ReopenRealignment.shared.setEnabled(v)
                    }
                ))
                .help("切回某个 App 时，若窗口宽度偏离上次复位或手动确认的布局，自动摆正一次。治照片等 App 重开时缩回旧尺寸。需要先用复位按钮摆正过一次该 App。")
            }

            Section {
                NumberRow("忽略复位的窗口面积", value: $ignoreResetArea,
                          formatter: areaFormatter, unit: "pt²",
                          help: "小于此面积的窗口不自动对齐。0 = 不限制。手动点复位按钮不受此限制。" + settingsUnitNote)
                // 忽略某个 App 不再在这里勾选：统一在下方「App 模式记录」里选「忽略」
                //（2026-12-07 三态化，旧例外列表的 skipReset 已迁移）。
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
                NumberRow("最小宽度", value: $minimumWidth, formatter: sizeFormatter,
                          unit: "pt", help: "宽度下限，优先于左右预留。" + settingsUnitNote)
            }

            Section("台前调度") {
                Toggle("台前调度检测", isOn: $stageManagerDetect)
                    .help("系统开启台前调度时，左右留出空白。")
                NumberRow("左右预留", value: $margin, formatter: sizeFormatter,
                          unit: "pt", help: "左右各留出该宽度。" + settingsUnitNote)
            }

            Section("窗口动画") {
                Toggle("平滑变化", isOn: $smoothAnimation)
                    .help("窗口逐帧平滑移动到目标位置。")
                if smoothAnimation {
                    NumberRow("每帧步长", value: $animationStepPt, formatter: stepFormatter,
                              unit: "pt", help: "每条边缘每帧移动多少点（速度上限）。默认 100，范围 0~100；0 = 不做过渡（瞬移）。")
                }
            }

            // 每个已复位过 / 手动添加过的 App 的模式记录（宽 / 窄，无缺省值）。
            // 复位按钮在「已摆正」时自动翻转这里的值，此处只是可视化 + 低频手动兜底。
            Section("App 模式记录") {
                AppModeListSection()
            }
        }
        .formStyle(.grouped)
    }
}
