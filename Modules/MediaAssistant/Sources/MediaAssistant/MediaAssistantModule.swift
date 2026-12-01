import AppKit
import SwiftUI

/// 03 媒体助手模块。能力：菜单 + 设置 + 生命周期。
final class MediaAssistantModule: ToolkitModule {
    let code = "03"
    let name = "媒体助手"
    let symbolName = "speaker.wave.2"
    let summary = "用显示器 OSD 控制外接显示器的亮度与音量，音频切走时自动切回。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec { MediaAssistantService.shared.menuItems() }
    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(MediaAssistantSettings()) }
    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { MediaAssistantService.shared.start() },
        stop: { MediaAssistantService.shared.stop() }
    )
}

private struct MediaAssistantSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("媒体助手在后台运行，没有独立图标，操作入口在工具箱菜单的 03 项里。")
                .foregroundStyle(.secondary)
            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("立即检查") { MediaAssistantService.shared.checkNow() }
                    Button("切回 HomePod") { MediaAssistantService.shared.switchBack() }
                    Button("亮度 +1") { MediaAssistantService.shared.brightnessUp() }
                    Button("音量 +1") { MediaAssistantService.shared.volumeUp() }
                }.padding(8)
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
