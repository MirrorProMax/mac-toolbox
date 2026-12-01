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
        if Preferences.homeLightFollowEnabled {
            items.append(.info("家庭灯跟随：" + HomeLightFollowService.shared.statusText))
        }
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
        start: {
            MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: false)
            HomeLightFollowService.shared.start()
        },
        stop: {
            HomeLightFollowService.shared.stop()
            MediaLevelService.shared.stop()
        }
    )
}

private struct BrightnessSettings: View {
    @ObservedObject private var follow = HomeLightFollowService.shared
    @AppStorage(Preferences.brightnessEnabledKey) private var enabled = Preferences.brightnessEnabledDefault
    @AppStorage(Preferences.smoothAnimationKey) private var smoothAnimation = Preferences.smoothAnimationDefault
    @AppStorage(Preferences.animationDurationKey) private var animationDurationMs = Preferences.animationDurationMsDefault
    @AppStorage(Preferences.homeLightFollowEnabledKey) private var followEnabled = Preferences.homeLightFollowEnabledDefault
    @AppStorage(Preferences.homeLightShortcutNameKey) private var shortcutName = ""
    @AppStorage(Preferences.homeLightDisplayKey) private var displayKey = ""
    @AppStorage(Preferences.homeLightMinKey) private var lampMin = Preferences.homeLightMinDefault
    @AppStorage(Preferences.homeLightMaxKey) private var lampMax = Preferences.homeLightMaxDefault
    @AppStorage(Preferences.homeDisplayMinKey) private var displayMin = Preferences.homeDisplayMinDefault
    @AppStorage(Preferences.homeDisplayMaxKey) private var displayMax = Preferences.homeDisplayMaxDefault
    @AppStorage(Preferences.homeLightPollKey) private var pollMs = Preferences.homeLightPollDefault
    private let msFormatter = integerFormatter(min: 16, max: 60000)
    private let percentFormatter = integerFormatter(min: 0, max: 100)
    private let pollFormatter = integerFormatter(min: Preferences.homeLightPollMin, max: Preferences.homeLightPollMax)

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
            GroupBox("家庭灯亮度跟随") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用灯亮度跟随", isOn: Binding(
                        get: { followEnabled },
                        set: { value in
                            followEnabled = value
                            Preferences.setHomeLightFollowEnabled(value)
                        }
                    ))
                    .help("读取「家庭」中某盏灯的亮度，按下面的映射自动调整显示器亮度；关闭后不再轮询。")

                    Text("macOS 普通 App 无法直接读取家庭配件（HomeKit 需要开发者签名）。请先在「快捷指令」建一条指令：添加「获取家庭状态 / Get the state of Home」→ 配件选目标灯（灯组选其中一盏）→ 状态选「亮度」，并把结果作为指令输出。本工具会定时读取这个 0~100 的数字。")
                        .font(.caption).foregroundStyle(.secondary)

                    SearchableShortcutPicker(
                        selection: Binding(
                            get: { shortcutName },
                            set: { value in
                                shortcutName = value
                                Preferences.setHomeLightShortcutName(value)
                            }
                        ),
                        names: follow.shortcutNames,
                        query: $follow.shortcutPickerQuery,
                        isPresented: $follow.shortcutPickerPresented
                    ) {
                        follow.refreshShortcutNames()
                    }

                    Picker("目标显示器", selection: $displayKey) {
                        Text("光标所在").tag("")
                        ForEach(follow.displays, id: \.stableKey) { display in
                            Text(DisplayResolver.name(for: display.id)).tag(display.stableKey)
                        }
                    }

                    NumberRow("灯最暗", value: $lampMin, formatter: percentFormatter, unit: "%",
                              help: "灯亮度低于此值按显示器最暗处理。默认 30。", fieldWidth: 55)
                    NumberRow("灯最亮", value: $lampMax, formatter: percentFormatter, unit: "%",
                              help: "灯亮度高于此值按显示器最亮处理。默认 100。", fieldWidth: 55)
                    NumberRow("显示器最暗", value: $displayMin, formatter: percentFormatter, unit: "%",
                              help: "对应「灯最暗」时的显示器亮度。默认 0。", fieldWidth: 55)
                    NumberRow("显示器最亮", value: $displayMax, formatter: percentFormatter, unit: "%",
                              help: "对应「灯最亮」时的显示器亮度。默认 100。", fieldWidth: 55)
                    NumberRow("读取间隔", value: $pollMs, formatter: pollFormatter, unit: "毫秒",
                              help: "默认 1500，范围 300~10000。间隔越短越跟手，但会更频繁地运行快捷指令。",
                              fieldWidth: 70)

                    HStack(spacing: 8) {
                        Text(follow.statusText).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("立即应用") { follow.applyNow() }
                    }
                }
                .padding(8)
            }
            .onAppear {
                follow.refreshShortcutNames()
                follow.refreshDisplays()
            }

            PermissionStatusView()
            Spacer()
        }
    }
}

/// 快捷指令选择器：按钮 + 可搜索弹层。
/// 搜索状态由 HomeLightFollowService 单例持有，避免轮询刷新时弹层被重建。
private struct SearchableShortcutPicker: View {
    @Binding var selection: String
    let names: [String]
    @Binding var query: String
    @Binding var isPresented: Bool
    let onRefresh: () -> Void

    /// 按名称本地化自然排序，再按输入过滤（中英文、数字混排都符合系统习惯）。
    private var filtered: [String] {
        let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                query = ""
                isPresented = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text(selection.isEmpty ? "未选择" : selection)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                }
                .frame(minWidth: 210, alignment: .leading)
            }
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("搜索快捷指令…", text: $query)
                        .textFieldStyle(.roundedBorder)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            shortcutRow(title: "未选择", value: "")
                            ForEach(filtered, id: \.self) { name in
                                shortcutRow(title: name, value: name)
                            }
                            if filtered.isEmpty {
                                Text("没有匹配的快捷指令")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 12)
                            }
                        }
                    }
                    .frame(width: 300, height: 260)

                    HStack {
                        Text("共 \(filtered.count) 条").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("取消") { isPresented = false }
                    }
                }
                .padding(12)
            }

            Button("刷新") { onRefresh() }
        }
    }

    private func shortcutRow(title: String, value: String) -> some View {
        Button {
            selection = value
            isPresented = false
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .frame(width: 14)
                    .opacity(selection == value ? 1 : 0)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }
}
