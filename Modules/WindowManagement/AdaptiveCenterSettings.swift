import SwiftUI
import AppKit

/// 01 自适应居中的设置面板。只保留与该功能相关的项。
struct AdaptiveCenterSettings: View {
    private let areaFormatter = integerFormatter(min: 0, max: 100_000_000)
    private let ratioFormatter = integerFormatter(min: 1, max: 20)
    private let stepFormatter = integerFormatter(min: 0, max: 1000)

    @AppStorage(Preferences.adaptiveCenterKey) private var adaptiveCenter = Preferences.adaptiveCenterDefault
    @AppStorage(Preferences.ignoreAdaptiveCenterAreaKey) private var ignoreArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.snapRatioKey) private var snapRatioPercent = Preferences.snapRatioPercentDefault
    @AppStorage(Preferences.hapticStrengthKey) private var hapticStrengthRaw = Preferences.hapticStrengthDefault
    @AppStorage(Preferences.adaptiveCenterStepPxKey) private var stepPx = Preferences.adaptiveCenterStepPxDefault
    @AppStorage(Preferences.adaptiveCenterAnimationKey) private var centerAnimation = Preferences.adaptiveCenterAnimationDefault
    /// 辅助功能授权状态：只用于界面提示，不参与轮询。
    @ObservedObject private var permission = PermissionMonitor.shared

    var body: some View {
        Form {
            Section("开关") {
                Toggle("自适应居中", isOn: Binding(
                    get: { adaptiveCenter },
                    set: { v in
                        adaptiveCenter = v
                        AdaptiveCenterManager.shared.setEnabled(v)
                        if v { AdaptiveCenterManager.shared.requestPermission() }
                        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
                    }
                ))
                .help("切换窗口或跨屏时自动居中。")
            }

            if !permission.trusted {
                Section("权限") {
                    HStack {
                        Text("需要「辅助功能」授权").foregroundStyle(.orange)
                        Spacer()
                        Button("去授权") { AdaptiveCenterManager.shared.requestPermission() }
                    }
                }
            }

            if adaptiveCenter {
                Section("居中动画") {
                    Toggle("启用居中动画", isOn: $centerAnimation)
                        .help("切换窗口 / 跨屏 / 磁吸居中时平滑滑到中心。关闭后直接瞬移到位。")
                    if centerAnimation {
                        NumberRow("每帧步长", value: $stepPx, formatter: stepFormatter,
                                  unit: "px",
                                  help: "切换窗口 / 跨屏 / 磁吸居中时，每帧移动多少逻辑像素。默认 100，范围 0~1000；0 = 不做过渡（瞬移）。")
                    }
                }
                Section("磁吸与反馈") {
                    NumberRow("磁吸范围", value: $snapRatioPercent, formatter: ratioFormatter,
                              unit: "%", help: "占屏幕宽或高的比例，1~20。", fieldWidth: 60)
                    Picker("震动强度", selection: $hapticStrengthRaw) {
                        Text("轻").tag(0); Text("中").tag(1); Text("强").tag(2)
                    }.pickerStyle(.segmented)
                    Button("测试震动") {
                        AdaptiveCenterManager.shared.testHaptic()
                    }
                    Text("需要 Force Touch 触控板，且手指接触触控板时才有震动。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                NumberRow("忽略自适应居中的窗口面积", value: $ignoreArea,
                          formatter: areaFormatter, unit: "pt²",
                          help: "小于此面积的窗口不居中。0 = 不限制。" + settingsUnitNote)
                IgnoredAppsSection(feature: .adaptiveCenter)
            } header: {
                Text("例外")
            }
        }
        .formStyle(.grouped)
        .onAppear { permission.start() }
    }
}
