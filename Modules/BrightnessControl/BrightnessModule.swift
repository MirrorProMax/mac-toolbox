import AppKit
import SwiftUI

/// #03 亮度控制。能力：菜单 + 设置 + 生命周期。
/// 底层 DDC / 按键引擎在 Core，本模块只负责亮度这一条通道的启用、菜单与设置。
final class BrightnessModule: ToolkitModule {
    let code = "03"
    let name = "亮度控制"
    let symbolName = "sun.max"
    let summary = "用显示器 OSD 控制外接显示器亮度，按键接管与平滑渐变。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    let menuSpec: MenuSpec? = MenuSpec {
        let svc = MediaLevelService.shared
        var items: [NSMenuItem] = [.info("亮度控制 v1.0")]
        if let target = svc.targetDisplay() {
            items.append(.info("目标显示器: \(DisplayResolver.name(for: target.id))（光标）"))
        }
        items.append(.info(svc.brightnessSummary()))
        if !svc.brightnessOn {
            items.append(.info("当前已关闭，去设置里开启"))
            return items
        }
        items.append(.separator())
        items.append(.action("亮度 +1 档", target: svc, action: #selector(MediaLevelService.brightnessUp)))
        items.append(.action("亮度 -1 档", target: svc, action: #selector(MediaLevelService.brightnessDown)))
        return items
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(BrightnessSettings()) }

    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: { MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: false) },
        stop: { MediaLevelService.shared.stop() }
    )
}

private struct BrightnessSettings: View {
    @AppStorage(Preferences.brightnessEnabledKey) private var enabled = Preferences.brightnessEnabledDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationDurationKey) private var animationDurationMs = Preferences.animationDurationMsDefault
    private let msFormatter = integerFormatter(min: 16, max: 60000)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用亮度控制", isOn: $enabled)
                .onChange(of: enabled) { _, value in Preferences.setBrightnessEnabled(value) }
                .help("开启后接管亮度键（F1/F2、K380 等）并显示菜单项；关闭后按键放行给系统。")

            GroupBox("快捷操作") {
                HStack(spacing: 10) {
                    Button("亮度 +1") { MediaLevelService.shared.brightnessUp() }
                    Button("亮度 -1") { MediaLevelService.shared.brightnessDown() }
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
