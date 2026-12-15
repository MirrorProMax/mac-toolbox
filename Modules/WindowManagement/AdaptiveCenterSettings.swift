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
    @AppStorage(Preferences.adaptiveCenterStepPtKey) private var stepPt = Preferences.adaptiveCenterStepPtDefault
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
                    if centerAnimation {
                        NumberRow("每帧步长", value: $stepPt, formatter: stepFormatter,
                                  unit: "pt",
                                  help: "")
                    }
                }
                Section("磁吸与反馈") {
                    NumberRow("磁吸范围", value: $snapRatioPercent, formatter: ratioFormatter,
                              unit: "%", help: "", fieldWidth: 60)
                    Picker("震动强度", selection: $hapticStrengthRaw) {
                        Text("轻").tag(0); Text("中").tag(1); Text("强").tag(2)
                    }.pickerStyle(.segmented)
                    Button("测试震动") {
                        AdaptiveCenterManager.shared.testHaptic()
                    }
                }
            }

            Section {
                NumberRow("忽略自适应居中的窗口面积", value: $ignoreArea,
                          formatter: areaFormatter, unit: "pt²",
                          help: "")
                IgnoredAppsSection(feature: .adaptiveCenter)
            } header: {
                Text("例外")
            }
        }
        .formStyle(.grouped)
        .onAppear { permission.start() }
    }
}
