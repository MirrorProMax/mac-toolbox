import SwiftUI

/// #07 系统监控的设置面板：四个子功能各占一个选项卡，呈现方式与 #01 / #02 一致。
/// 选中页签持久化到 `settingsTab.07`（重开恢复上次停留页）。
/// 四个开关的偏好键（systemMonitor*）不含编号，是持久化契约，保持不变。
struct SystemMonitorSettings: View {
    @AppStorage("settingsTab.07") private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            CPUMonitorSettings()
                .tabItem { Label("1. CPU", systemImage: "cpu") }.tag(0)
            GPUMonitorSettings()
                .tabItem { Label("2. GPU", systemImage: "gauge.medium") }.tag(1)
            RAMMonitorSettings()
                .tabItem { Label("3. 内存", systemImage: "memorychip") }.tag(2)
            TemperatureMonitorSettings()
                .tabItem { Label("4. 温度", systemImage: "thermometer") }.tag(3)
        }
        // 贴合详情区可用高度，不设 minHeight（minHeight 会把设置窗口根视图撑爆、
        // 顶部大标题被 titlebar 裁掉，#02 有过实录）。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - #07-1 CPU 占用率
private struct CPUMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorCPUKey) private var enabled = Preferences.systemMonitorCPUDefault

    var body: some View {
        Form {
            GroupBox("#07-1  CPU 占用率") {
                Toggle("菜单栏显示图标", isOn: $enabled)
                Text("圆环长度 = 所有核心的 user+system+nice / 全部 tick。绿 < 60%，橙 60–85%，红 > 85%。")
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

// MARK: - #07-2 GPU 占用率
private struct GPUMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorGPUKey) private var enabled = Preferences.systemMonitorGPUDefault

    var body: some View {
        Form {
            GroupBox("#07-2  GPU 占用率") {
                Toggle("菜单栏显示图标", isOn: $enabled)
                Text("圆环长度 = 设备利用率。阈值更高（橙 70% / 红 90%），因为桌面合成本身就常年占用 40–50%。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - #07-3 内存压力
private struct RAMMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorRAMKey) private var enabled = Preferences.systemMonitorRAMDefault

    var body: some View {
        Form {
            GroupBox("#07-3  内存压力") {
                Toggle("菜单栏显示图标", isOn: $enabled)
                Text("圆环长度 = 内存占用率（B 口径），颜色 = 系统压力等级；末尾白色尾段 = 可回收部分。可能出现「环快满了仍是绿色」，说明压力不大。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - #07-4 芯片温度
private struct TemperatureMonitorSettings: View {
    @AppStorage(Preferences.systemMonitorTempKey) private var enabled = Preferences.systemMonitorTempDefault

    var body: some View {
        Form {
            GroupBox("#07-4  芯片温度") {
                Toggle("菜单栏显示图标", isOn: $enabled)
                Text("彩色弧 = 最低温，白色尾段延伸到最高温；颜色按最高温（绿 < 60°C / 橙 60–80°C / 红 > 80°C）。后台每秒采集一次，不阻塞界面。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
