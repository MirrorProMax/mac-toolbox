import SwiftUI
import AppKit

/// 设置面板公共 UI。01 / 02 的数值行布局完全相同，统一放 Core 避免漂移。

/// 所有长度 / 面积数值的单位说明。
let settingsUnitNote = "长度和面积以屏幕点（pt）为单位。"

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

/// 辅助功能授权状态的轻量观察者。
/// 命令行 `swiftc` 没有 SwiftUI 宏插件，不能用 `@State`，所以用 `ObservableObject` + 定时比对。
/// 只在状态真的变化时才发通知，避免每秒重绘设置面板。
final class PermissionMonitor: ObservableObject {
    static let shared = PermissionMonitor()

    @Published private(set) var trusted = AXIsProcessTrusted()

    private var timer: Timer?

    private init() {}

    /// 幂等：设置面板出现时调用，重复调用不会叠加定时器。
    func start() {
        trusted = AXIsProcessTrusted()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = AXIsProcessTrusted()
            if now != self.trusted { self.trusted = now }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 设置面板关闭时调用：没有订阅者就不再每秒查询授权状态。
    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// 辅助功能授权状态行（无 GroupBox 包装）：应用设置与模块面板共用。
/// 辅助功能是应用级 TCC 授权（整个 App 共用一次授权），权威展示位在「应用设置」。
/// 未授权时提供「去授权」按钮：只有用户点它才弹系统授权框，
/// 模块启动与运行时轮询一律不主动弹（否则 macOS 会反复弹「设备控制和数据访问」）。
struct PermissionStatusRow: View {
    @ObservedObject private var permission = PermissionMonitor.shared

    var body: some View {
        HStack {
            Text("辅助功能")
            Spacer()
            Text(permission.trusted ? "已授权" : "未授权")
                .foregroundStyle(permission.trusted ? .green : .orange)
            if !permission.trusted {
                Button("去授权") {
                    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as CFString
                    _ = AXIsProcessTrustedWithOptions([key: kCFBooleanTrue!] as CFDictionary)
                }
            }
        }
        .onAppear { permission.start() }
    }
}

/// 模块面板用的 GroupBox 包装版本。
struct PermissionStatusView: View {
    var body: some View {
        GroupBox("权限") {
            PermissionStatusRow().padding(8)
        }
    }
}
