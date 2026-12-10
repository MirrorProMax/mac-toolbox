import SwiftUI

/// #08 系统监控的设置面板：三个图标各自一个开关。
struct SystemMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorCPUKey) private var cpu = Preferences.systemMonitorCPUDefault
    @AppStorage(Preferences.systemMonitorGPUKey) private var gpu = Preferences.systemMonitorGPUDefault
    @AppStorage(Preferences.systemMonitorRAMKey) private var ram = Preferences.systemMonitorRAMDefault

    var body: some View {
        Form {
            Section("菜单栏图标") {
                Toggle("CPU 占用率", isOn: $cpu)
                    .help("菜单栏显示圆环图标，长度表示 CPU 总占用率。")
                Toggle("GPU 占用率", isOn: $gpu)
                    .help("菜单栏显示圆环图标，长度表示 GPU 设备利用率。")
                Toggle("内存压力", isOn: $ram)
                    .help("菜单栏显示圆环图标：长度表示内存占用率，颜色表示系统压力等级。")
            }

            Section("说明") {
                Text("圆环长度 = 占用率，颜色 = 压力：绿 < 60%，橙 60–85%，红 > 85%。"
                     + "GPU 的阈值更高（70% / 90%），因为桌面合成本身就常年占用 40–50%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("内存项颜色直接取系统内存压力等级（正常 / 警告 / 严重），"
                     + "所以可能出现「环已接近满、颜色仍是绿」——这是正常的，说明内存压力不大。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("每秒采样一次，三项合计约 0.05ms，开销可忽略。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
