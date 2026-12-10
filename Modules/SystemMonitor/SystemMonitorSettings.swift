import SwiftUI

/// #07 系统监控的设置面板：四个子功能各自一个开关。
/// 每个子功能用带编号的 GroupBox 分组（#07-1 CPU / #07-2 GPU / #07-3 内存 / #07-4 温度），
/// 编号与菜单栏图标顺序、statusItemSpecs 数组顺序一一对应，便于按编号沟通。
struct SystemMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorCPUKey) private var cpu = Preferences.systemMonitorCPUDefault
    @AppStorage(Preferences.systemMonitorGPUKey) private var gpu = Preferences.systemMonitorGPUDefault
    @AppStorage(Preferences.systemMonitorRAMKey) private var ram = Preferences.systemMonitorRAMDefault
    @AppStorage(Preferences.systemMonitorTempKey) private var temp = Preferences.systemMonitorTempDefault

    var body: some View {
        Form {
            GroupBox("#07-1  CPU 占用率") {
                Toggle("菜单栏显示图标", isOn: $cpu)
                Text("圆环长度 = 所有核心的 user+system+nice / 全部 tick。绿 < 60%，橙 60–85%，红 > 85%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            GroupBox("#07-2  GPU 占用率") {
                Toggle("菜单栏显示图标", isOn: $gpu)
                Text("圆环长度 = 设备利用率。阈值更高（橙 70% / 红 90%），因为桌面合成本身就常年占用 40–50%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            GroupBox("#07-3  内存压力") {
                Toggle("菜单栏显示图标", isOn: $ram)
                Text("圆环长度 = 内存占用率（B 口径），颜色 = 系统压力等级；末尾白色尾段 = 可回收部分。可能出现「环快满了仍是绿色」，说明压力不大。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            GroupBox("#07-4  芯片温度") {
                Toggle("菜单栏显示图标", isOn: $temp)
                Text("彩色弧 = 最低温，白色尾段延伸到最高温；颜色按最高温（绿 < 60°C / 橙 60–80°C / 红 > 80°C）。后台每秒采集一次，不阻塞界面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("通用说明") {
                Text("圆环以动画平滑过渡到实际值，不会每秒硬跳；底层采样节奏不变。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("CPU / GPU / 内存三项合计约 0.05ms；温度全扫 40 个传感器约 42ms，在后台队列采样。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
