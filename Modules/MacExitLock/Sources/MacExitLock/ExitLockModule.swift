import AppKit
import SwiftUI

/// 04 退出锁模块。能力：菜单 + 设置 + 生命周期。
final class ExitLockModule: ToolkitModule {
    let code = "04"
    let name = "退出锁"
    let symbolName = "lock"
    let summary = "拦截 Cmd+Q，需要确认后才退出，避免误操作。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec { ExitLockService.shared.menuItems() }
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(ExitLockSettings()) }
    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { ExitLockService.shared.start() },
        stop: { ExitLockService.shared.stop() }
    )
}

private struct ExitLockSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("退出锁拦截 Cmd+Q，避免误退出。详细规则在其专属设置窗口里。")
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("打开退出锁详细设置…") { ExitLockService.shared.showPreferences() }
                Button("打开诊断日志") { ExitLockService.shared.showDiagnosticLog() }
            }
            GroupBox("权限") {
                HStack {
                    Text("辅助功能权限")
                    Spacer()
                    Text(AXIsProcessTrusted() ? "已授予" : "未授予")
                        .foregroundStyle(AXIsProcessTrusted() ? .green : .orange)
                }.padding(8)
            }
            Spacer()
        }
    }
}
