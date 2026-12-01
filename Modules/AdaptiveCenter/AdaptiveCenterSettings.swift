import SwiftUI
import AppKit

/// 02 自适应居中的设置面板。只保留与该功能相关的项。
struct AdaptiveCenterSettings: View {
    private let areaFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 0; f.maximum = 100_000_000; return f
    }()
    private let ratioFormatter: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .none
        f.minimum = 1; f.maximum = 20; return f
    }()

    @AppStorage(Preferences.adaptiveCenterKey) private var adaptiveCenter = Preferences.adaptiveCenterDefault
    @AppStorage(Preferences.ignoreAdaptiveCenterAreaKey) private var ignoreArea = Preferences.windowAreaDefault
    @AppStorage(Preferences.snapRatioKey) private var snapRatioPercent = Preferences.snapRatioPercentDefault
    @AppStorage(Preferences.hapticStrengthKey) private var hapticStrengthRaw = Preferences.hapticStrengthDefault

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
                Toggle("自适应居中", isOn: Binding(
                    get: { adaptiveCenter },
                    set: { v in
                        adaptiveCenter = v
                        AdaptiveCenterManager.shared.setEnabled(v)
                        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
                    }
                ))
                .help("首次激活 / 跨屏自动居中；居中时拉伸锁定中心；拖进 / 拖出中心磁吸范围各震动一下。开启时菜单栏额外显示一个独立图标。")
            }

            if adaptiveCenter {
                Section("磁吸与反馈") {
                    numberRow("吸附率", value: $snapRatioPercent, formatter: ratioFormatter,
                              unit: "%", help: "中心磁吸范围占屏幕可见区宽 / 高的百分比，默认 8，范围 1~20。", fieldWidth: 60)
                    Picker("震动强度", selection: $hapticStrengthRaw) {
                        Text("轻").tag(0); Text("中").tag(1); Text("强").tag(2)
                    }.pickerStyle(.segmented)
                }
            }

            Section {
                numberRow("忽略自适应居中的窗口面积", value: $ignoreArea,
                          formatter: areaFormatter, unit: "逻辑分辨率²",
                          help: "窗口宽×高不超过此值时，自适应居中对该窗口不生效。默认 240000；0 = 不启用。" + unitNote)
                IgnoredAppsSection(features: [.adaptiveCenter])
            } header: {
                Text("例外")
            } footer: {
                Text("勾选哪个，自适应居中就对该 App 不生效。未列出的 App 仍按上面的面积规则跳过。")
            }
        }
        .formStyle(.grouped)
    }
}
