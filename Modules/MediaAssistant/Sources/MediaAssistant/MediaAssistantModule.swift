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
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationDurationKey) private var animationDurationMs = Preferences.animationDurationMsDefault
    private let msFormatter = integerFormatter(min: 16, max: 60000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("媒体助手在后台运行，没有独立图标，操作入口在工具箱菜单的 #03 项里。")
                .foregroundStyle(.secondary)
            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("立即检查") { MediaAssistantService.shared.checkNow() }
                    Button("切回 HomePod") { MediaAssistantService.shared.switchBack() }
                    Button("亮度 +1") { MediaAssistantService.shared.brightnessUp() }
                    Button("音量 +1") { MediaAssistantService.shared.volumeUp() }
                }.padding(8)
            }
            GroupBox("亮度变化") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("平滑变化", isOn: $smoothAnimation)
                        .help("按键调亮度时在设定时长内渐变到目标档位；关闭则瞬间跳变。与 #01 窗口动画共用此开关。")
                    if smoothAnimation {
                        NumberRow("动画时长", value: $animationDurationMs, formatter: msFormatter,
                                  unit: "毫秒", help: "默认 200，范围 16~60000。与 #01 窗口动画共用。",
                                  fieldWidth: 70)
                    }
                }.padding(8)
            }
            PermissionStatusView()
            Spacer()
        }
    }
}
