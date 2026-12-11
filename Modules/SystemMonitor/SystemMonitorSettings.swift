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

/// @AppStorage 写入标准域（键不变），这里把四个开关值与 GPU 平均次数镜像到共享 plist。
/// helper 按采样间隔读该文件决定显隐（CPU 1s、其余 0.5s）；GPU helper 每次采样读次数，无需跨进程通知。
private func syncBridge(gpuAverage: Int? = nil) {
    let standard = UserDefaults.standard
    var values: [IndicatorKind: Bool] = [:]
    for k in IndicatorKind.allCases {
        values[k] = standard.object(forKey: k.preferenceKey) != nil
            ? standard.bool(forKey: k.preferenceKey) : true
    }
    StatusBridge.writeAll(values, gpuAverage: gpuAverage)
}

private struct IndicatorToggle: View {
    let kind: IndicatorKind
    @AppStorage private var enabled: Bool

    init(kind: IndicatorKind) {
        self.kind = kind
        _enabled = AppStorage(wrappedValue: true, kind.preferenceKey)
    }

    var body: some View {
        Toggle("", isOn: Binding(
            get: { enabled },
            set: { newValue in
                enabled = newValue
                syncBridge()
            }
        )).labelsHidden()
    }
}

// MARK: - #07-1 CPU 占用率
private struct CPUMonitorSettings: View {
    var body: some View {
        Form {
            HStack {
                Text("启用")
                Spacer()
                IndicatorToggle(kind: .cpu)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - #07-2 GPU 占用率
private struct GPUMonitorSettings: View {
    // 键与 Preferences.systemMonitorGPUAverageKey 一致；偏好键字面值不动。
    @AppStorage("systemMonitorGPUAverage") private var average = 3

    var body: some View {
        Form {
            HStack {
                Text("启用")
                Spacer()
                IndicatorToggle(kind: .gpu)
            }
            NumberRow("取最近", value: Binding(
                get: { average },
                set: { newValue in
                    average = newValue
                    syncBridge(gpuAverage: newValue)
                }
            ), formatter: integerFormatter(min: StatusBridge.gpuAverageMin,
                                           max: StatusBridge.gpuAverageMax),
               unit: "次", help: "按最近几次采样的平均值显示", fieldWidth: 44)
        }
        .formStyle(.grouped)
    }
}

// MARK: - #07-3 内存压力
private struct RAMMonitorSettings: View {
    var body: some View {
        Form {
            HStack {
                Text("启用")
                Spacer()
                IndicatorToggle(kind: .ram)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - #07-4 芯片温度
private struct TemperatureMonitorSettings: View {
    var body: some View {
        Form {
            HStack {
                Text("启用")
                Spacer()
                IndicatorToggle(kind: .temp)
            }
        }
        .formStyle(.grouped)
    }
}
