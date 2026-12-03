import SwiftUI

/// App 层通用设置：只放与整个应用有关、与具体模块无关的项目。
/// 功能模块的「是否启用」和各自参数一律留在模块自己的设置面板里。
struct ToolboxGeneralSettingsView: View {
    var body: some View {
        Form {
            Section("启动") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { LoginItemManager.isEnabled },
                    set: { LoginItemManager.setLaunchAtLogin($0) }
                ))
                .help("登录 Mac 时自动打开工具箱。")
            }

            // 辅助功能是应用级授权（所有模块共用一次 TCC 授权），统一在这里展示，
            // 不再散落在各模块设置面板里。
            Section("权限") {
                PermissionStatusRow()
            }
        }
        .formStyle(.grouped)
    }
}
