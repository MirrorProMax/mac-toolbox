import SwiftUI
import AppKit

/// 01 复位当前窗口的设置面板。只保留与该功能相关的项。
struct WindowResetSettings: View {
    private let areaFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 0; f.maximum = 100_000_000; return f
    }()
    private let pixelFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 0; f.maximum = 10000; return f
    }()
    private let msFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 16; f.maximum = 60000; return f
    }()
    private let ratioFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 1; f.maximum = 20; return f
    }()

    @AppStorage(Preferences.windowResetKey) private var windowReset = Preferences.windowResetDefault
    @AppStorage(Preferences.launchKey) private var launchAtLogin = false
    @AppStorage(Preferences.ignoreResetAreaKey) private var ignoreResetArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.portraitAdaptiveKey) private var portraitAdaptive = false
    @AppStorage(Preferences.narrowWidthSourceKey) private var narrowWidthSourceRaw = 0
    @AppStorage(Preferences.minimumWidthKey) private var minimumWidth = Preferences.minimumWidthDefault
    @AppStorage(Preferences.stageManagerDetectKey) private var stageManagerDetect = Preferences.stageManagerDetectDefault
    @AppStorage(Preferences.marginKey) private var margin = Preferences.marginDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationDurationKey) private var animationDurationMs = Preferences.animationDurationMsDefault

    private let unitNote = "所有长度 / 面积数值按 macOS 逻辑分辨率（点 pt）计算，Retina 屏 1 点 = 2 物理像素。"

    private func numberRow(_ title: String, value: Binding<Int>, formatter: NumberFormatter,
                           unit: String, help: String, fieldWidth: CGFloat = 100) -> some View {
        HStack(spacing: 8) {
            Text(title).help(help)
            Spacer(minLength: 12)
            TextField("", value: value, formatter: formatter)
                .textFieldStyle(.roundedBorder).frame(width: fieldWidth)
                .multilineTextAlignment(.trailing).help(help)
            Text(unit).help(help)
        }
    }

    var body: some View {
        Form {
            Section("开关") {
                Toggle("复位当前窗口", isOn: $windowReset)
                    .help("开启后菜单栏才显示「复位当前窗口」按钮；关闭时该按钮隐藏。")
            }

            Section("启动") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { launchAtLogin },
                    set: { v in launchAtLogin = v; LoginItemManager.setLaunchAtLogin(v) }
                )).help("随 macOS 登录时自动启动本应用。")
            }

            Section {
                numberRow("忽略复位的窗口面积", value: $ignoreResetArea,
                          formatter: areaFormatter, unit: "逻辑分辨率²",
                          help: "窗口宽×高不超过此值时，点复位图标对该窗口不生效。默认 240000；0 = 不启用。" + unitNote)
                IgnoredAppsSection(features: [.reset])
            } header: {
                Text("复位规则")
            } footer: {
                Text("勾选哪个，复位就对该 App 不生效。未列出的 App 仍按上面的面积规则跳过。")
            }

            Section("窗口布局") {
                Toggle("竖屏自适应", isOn: $portraitAdaptive)
                    .help("屏幕高 > 宽时优先：宽度取屏幕宽度、左右不预留；下方选项均不生效。")
                Picker("窄窗口模式", selection: $narrowWidthSourceRaw) {
                    Text("屏幕宽度的一半").tag(0)
                    Text("屏幕的高度").tag(1)
                }.pickerStyle(.segmented)
                numberRow("最小宽度", value: $minimumWidth, formatter: pixelFormatter,
                          unit: "逻辑分辨率", help: "宽模式宽度下限，默认 1710，优先级高于左右预留。" + unitNote)
            }

            Section("台前调度") {
                Toggle("台前调度检测", isOn: $stageManagerDetect)
                    .help("开启：系统台前调度开启时左右预留；关闭：一律不预留。")
                numberRow("左右预留", value: $margin, formatter: pixelFormatter,
                          unit: "逻辑分辨率", help: "宽模式左右各预留该值，默认 245。" + unitNote)
            }

            Section("窗口动画") {
                Toggle("平滑变化", isOn: $smoothAnimation)
                    .help("窗口移动与拉伸在设定时长内平滑完成；只改变到达方式，不影响布局规则。")
                if smoothAnimation {
                    numberRow("动画时长", value: $animationDurationMs, formatter: msFormatter,
                              unit: "毫秒", help: "默认 200，范围 16~60000。")
                }
            }
        }
        .formStyle(.grouped)
    }
}
