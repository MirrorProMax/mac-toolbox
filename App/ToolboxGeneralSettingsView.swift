import SwiftUI

/// App 层通用设置：只放与整个应用有关、与具体模块无关的项目。
/// 功能模块的「是否启用」和各自参数一律留在模块自己的设置面板里。
struct ToolboxGeneralSettingsView: View {
    @AppStorage(Preferences.dropZoneHoverHideMsKey)
    private var dropZoneHoverHideMs = Preferences.dropZoneHoverHideMsDefault

    var body: some View {
        Form {
            Section("启动") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { LoginItemManager.isEnabled },
                    set: { LoginItemManager.setLaunchAtLogin($0) }
                ))
            }

            // 辅助功能是应用级授权（所有模块共用一次 TCC 授权），统一在这里展示，
            // 不再散落在各模块设置面板里。
            Section("权限") {
                PermissionStatusRow()
            }

            Section("文件投放区") {
                NumberRow("悬停自动关闭",
                          value: $dropZoneHoverHideMs,
                          formatter: integerFormatter(min: 0, max: 600000),
                          unit: "ms",
                          help: "")
                    .onChange(of: dropZoneHoverHideMs) { _, value in
                        UserDefaults.standard.set(
                            min(max(value, 0), 600000),
                            forKey: Preferences.dropZoneHoverHideMsKey)
                    }
            }
        }
        .formStyle(.grouped)
    }
}
