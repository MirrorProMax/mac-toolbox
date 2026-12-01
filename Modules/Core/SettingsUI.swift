import SwiftUI
import AppKit

/// 设置面板公共 UI。01 / 02 的数值行布局完全相同，统一放 Core 避免漂移。

/// 所有长度 / 面积数值的单位说明。
let settingsUnitNote = "所有长度 / 面积数值按 macOS 逻辑分辨率（点 pt）计算，Retina 屏 1 点 = 2 物理像素。"

/// 生成限定范围的整数输入格式化器。
func integerFormatter(min: Int, max: Int) -> NumberFormatter {
    let f = NumberFormatter()
    f.numberStyle = .none
    f.minimum = NSNumber(value: min)
    f.maximum = NSNumber(value: max)
    return f
}

/// 一行「标题 + 数值输入框 + 单位」，帮助文字同时挂在标题、输入框和单位上。
struct NumberRow: View {
    let title: String
    @Binding var value: Int
    let formatter: NumberFormatter
    let unit: String
    let help: String
    var fieldWidth: CGFloat = 100

    init(_ title: String, value: Binding<Int>, formatter: NumberFormatter,
         unit: String, help: String, fieldWidth: CGFloat = 100) {
        self.title = title
        self._value = value
        self.formatter = formatter
        self.unit = unit
        self.help = help
        self.fieldWidth = fieldWidth
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).help(help)
            Spacer(minLength: 12)
            TextField("", value: $value, formatter: formatter)
                .textFieldStyle(.roundedBorder).frame(width: fieldWidth)
                .multilineTextAlignment(.trailing).help(help)
            Text(unit).help(help)
        }
    }
}

/// macOS 辅助功能权限状态展示（03 / 04 设置面板相同）。
struct PermissionStatusView: View {
    var body: some View {
        GroupBox("权限") {
            HStack {
                Text("辅助功能权限")
                Spacer()
                Text(AXIsProcessTrusted() ? "已授予" : "未授予")
                    .foregroundStyle(AXIsProcessTrusted() ? .green : .orange)
            }.padding(8)
        }
    }
}
