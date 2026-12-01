import SwiftUI
import AppKit

/// 02 自适应居中的设置面板。只保留与该功能相关的项。
struct AdaptiveCenterSettings: View {
    private let areaFormatter = integerFormatter(min: 0, max: 100_000_000)
    private let ratioFormatter = integerFormatter(min: 1, max: 20)

    @AppStorage(Preferences.adaptiveCenterKey) private var adaptiveCenter = Preferences.adaptiveCenterDefault
    @AppStorage(Preferences.ignoreAdaptiveCenterAreaKey) private var ignoreArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.snapRatioKey) private var snapRatioPercent = Preferences.snapRatioPercentDefault
    @AppStorage(Preferences.hapticStrengthKey) private var hapticStrengthRaw = Preferences.hapticStrengthDefault

    var body: some View {
        Form {
            Section("开关") {
                Toggle("自适应居中", isOn: Binding(
                    get: { adaptiveCenter },
                    set: { v in
                        adaptiveCenter = v
                        AdaptiveCenterManager.shared.setEnabled(v)
                        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
                    }
                ))
                .help("首次激活 / 跨屏自动居中；居中时拉伸锁定中心；拖进 / 拖出中心磁吸范围各震动一下。")
            }

            if adaptiveCenter {
                Section("磁吸与反馈") {
                    NumberRow("吸附率", value: $snapRatioPercent, formatter: ratioFormatter,
                              unit: "%", help: "中心磁吸范围占屏幕可见区宽 / 高的百分比，默认 8，范围 1~20。", fieldWidth: 60)
                    Picker("震动强度", selection: $hapticStrengthRaw) {
                        Text("轻").tag(0); Text("中").tag(1); Text("强").tag(2)
                    }.pickerStyle(.segmented)
                    HStack(spacing: 8) {
                        Button("测试震动") {
                            AdaptiveCenterManager.shared.testHaptic()
                        }
                        Text("点此用「中」档试一下，确认本机触控板能产生触觉。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("震动仅在拖动窗口跨过中心磁吸范围边界时触发（进 / 出各一次）。Apple 限制：手指需正接触 Force Touch 触控板，系统可能忽略反馈；无触控板则无震动。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                NumberRow("忽略自适应居中的窗口面积", value: $ignoreArea,
                          formatter: areaFormatter, unit: "逻辑分辨率²",
                          help: "窗口宽×高不超过此值时，自适应居中对该窗口不生效。默认 240000；0 = 不启用。" + settingsUnitNote)
                IgnoredAppsSection(feature: .adaptiveCenter)
            } header: {
                Text("例外")
            } footer: {
                Text("列表中的 App 不参与自适应居中；未列出的 App 仍按上面的面积规则跳过。")
            }
        }
        .formStyle(.grouped)
    }
}
