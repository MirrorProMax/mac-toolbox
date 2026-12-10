import SwiftUI

/// #07 系统监控的设置面板：四个图标各自一个开关。
struct SystemMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorCPUKey) private var cpu = Preferences.systemMonitorCPUDefault
    @AppStorage(Preferences.systemMonitorGPUKey) private var gpu = Preferences.systemMonitorGPUDefault
    @AppStorage(Preferences.systemMonitorRAMKey) private var ram = Preferences.systemMonitorRAMDefault
    @AppStorage(Preferences.systemMonitorTempKey) private var temp = Preferences.systemMonitorTempDefault

    var body: some View {
        Form {
            Section("菜单栏图标") {
                Toggle("CPU 占用率", isOn: $cpu)
                    .help("菜单栏显示圆环图标，长度表示 CPU 总占用率。")
                Toggle("GPU 占用率", isOn: $gpu)
                    .help("菜单栏显示圆环图标，长度表示 GPU 设备利用率。")
                Toggle("内存压力", isOn: $ram)
                    .help("菜单栏显示圆环图标：长度表示内存占用率，颜色表示系统压力等级。")
                Toggle("芯片温度", isOn: $temp)
                    .help("彩色弧到最低温，白色尾段延伸到最高温；颜色按最高温（< 60°C 绿 / 60–80°C 橙 / > 80°C 红）。")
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
                Text("温度在后台采样（每秒发起一次，全扫约 42ms，不阻塞界面）；CPU/GPU/内存合计约 0.05ms。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("圆环以动画平滑过渡到实际值，不会每秒硬跳；底层采样节奏不变。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
