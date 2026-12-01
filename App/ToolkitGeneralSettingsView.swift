import SwiftUI

/// App 层通用设置：只放与整个应用有关、与具体模块无关的项目。
/// 功能模块的「是否启用」和各自参数一律留在模块自己的设置面板里。
struct ToolkitGeneralSettingsView: View {
    var body: some View {
        Form {
            Section("启动") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { LoginItemManager.isEnabled },
                    set: { LoginItemManager.setLaunchAtLogin($0) }
                ))
                .help("随 macOS 登录自动启动整个 Mac 工具箱。这是 App 级设置，与单个功能是否启用无关。")
            }

            Section("说明") {
                Text("功能模块（#01、#02 …）的启用开关与参数，请在左侧选择对应编号后设置。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
