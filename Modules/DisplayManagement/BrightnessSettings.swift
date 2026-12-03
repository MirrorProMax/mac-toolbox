import SwiftUI
import AppKit

/// #02-1 亮度控制的设置面板。底层 DDC / 按键逻辑在 Core（`MediaLevelService` / `NativeLevel`）。
struct BrightnessSettings: View {
    @AppStorage(Preferences.brightnessEnabledKey) private var enabled = Preferences.brightnessEnabledDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("亮度控制") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用亮度控制", isOn: $enabled)
                        .onChange(of: enabled) { _, value in Preferences.setBrightnessEnabled(value) }
                        .help("开启后用亮度键调节外接显示器。")

                    HStack(spacing: 10) {
                        Button("调亮一档") { MediaLevelService.shared.brightnessUp() }
                        Button("调暗一档") { MediaLevelService.shared.brightnessDown() }
                    }

                    Toggle("平滑变化", isOn: $smoothAnimation)
                        .help("亮度逐档平滑逼近目标档位。")
                }.padding(8)
            }

            PermissionStatusView()
            Spacer()
        }
    }
}
