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
        // 两个子功能各自成段，编号固定写在标题里：
        // #03-1 亮度控制、#03-2 家庭灯亮度跟随。
        var items: [NSMenuItem] = [.info("#03-1  亮度控制")]
        if let target = svc.targetDisplay() {
            items.append(.info("目标显示器：\(DisplayResolver.name(for: target.id))（光标）"))
        }
        items.append(.info(svc.brightnessSummary()))
        if svc.brightnessOn {
            items.append(.action("调亮一档", target: svc, action: #selector(MediaLevelService.brightnessUp)))
            items.append(.action("调暗一档", target: svc, action: #selector(MediaLevelService.brightnessDown)))
        } else {
            items.append(.info("已关闭"))
        }
        items.append(.separator())
        items.append(.info("#03-2  家庭灯亮度跟随"))
        items.append(.info(Preferences.homeLightFollowEnabled
                           ? HomeLightFollowService.shared.statusText : "已关闭"))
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
    @AppStorage(Preferences.homeLightFollowEnabledKey) private var followEnabled = Preferences.homeLightFollowEnabledDefault
    @AppStorage(Preferences.homeLightShortcutNameKey) private var shortcutName = ""
    @AppStorage(Preferences.homeLightDisplayKey) private var displayKey = ""
    @AppStorage(Preferences.homeLightMinKey) private var lampMin = Preferences.homeLightMinDefault
    @AppStorage(Preferences.homeLightMaxKey) private var lampMax = Preferences.homeLightMaxDefault
    @AppStorage(Preferences.homeDisplayMinKey) private var displayMin = Preferences.homeDisplayMinDefault
    @AppStorage(Preferences.homeDisplayMaxKey) private var displayMax = Preferences.homeDisplayMaxDefault
    @AppStorage(Preferences.homeLightOnUnlockKey) private var onUnlock = Preferences.homeLightOnUnlockDefault
    @AppStorage(Preferences.homeLightZeroToMaxKey) private var zeroToMax = Preferences.homeLightZeroToMaxDefault
    @AppStorage(Preferences.homeLightPollEnabledKey) private var pollEnabled = Preferences.homeLightPollEnabledDefault
    @AppStorage(Preferences.homeLightPollKey) private var pollMs = Preferences.homeLightPollDefault
    private let percentFormatter = integerFormatter(min: 0, max: 100)
    private let pollFormatter = integerFormatter(min: Preferences.homeLightPollMin, max: Preferences.homeLightPollMax)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("#03-1  亮度控制") {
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

            GroupBox("#03-2  家庭灯亮度跟随") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("启用灯亮度跟随", isOn: Binding(
                        get: { followEnabled },
                        set: { value in
                            followEnabled = value
                            Preferences.setHomeLightFollowEnabled(value)
                        }
                    ))
                    .help("按灯的亮度自动调节显示器。")

                    Text("先在「快捷指令」中用「获取家庭状态」读取灯的亮度，并把 0~100 的结果作为指令输出。")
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
                    .onChange(of: displayKey) { _, value in
                        // 必须发通知：换屏后要清除上次的百分比缓存，否则相同亮度不会写入新显示器。
                        Preferences.setHomeLightDisplayStableKey(value)
                    }

                    NumberRow("灯最暗", value: $lampMin, formatter: percentFormatter, unit: "%",
                              help: "低于此值按显示器最暗处理。", fieldWidth: 55)
                    NumberRow("灯最亮", value: $lampMax, formatter: percentFormatter, unit: "%",
                              help: "高于此值按显示器最亮处理。", fieldWidth: 55)
                    NumberRow("显示器最暗", value: $displayMin, formatter: percentFormatter, unit: "%",
                              help: "「灯最暗」对应的显示器亮度。", fieldWidth: 55)
                    NumberRow("显示器最亮", value: $displayMax, formatter: percentFormatter, unit: "%",
                              help: "「灯最亮」对应的显示器亮度。", fieldWidth: 55)

                    Toggle("关灯时显示器开最亮", isOn: Binding(
                        get: { zeroToMax },
                        set: { value in
                            zeroToMax = value
                            Preferences.setHomeLightZeroToMax(value)
                        }
                    ))
                    .help("灯亮度为 0 时不用最暗，而是恢复最大亮度（100%）。关灯通常是白天，直接开最亮。")

                    Toggle("解锁 / 唤醒时同步", isOn: $onUnlock)
                        .help("屏幕解锁或系统唤醒后读一次灯亮度，不周期性运行快捷指令。")
                    Toggle("低频兜底轮询", isOn: Binding(
                        get: { pollEnabled },
                        set: { value in
                            pollEnabled = value
                            Preferences.setHomeLightPollEnabled(value)
                        }
                    ))
                    .help("默认关闭。开启后会定时运行快捷指令，菜单栏可能出现运行提示。")
                    if pollEnabled {
                        NumberRow("轮询间隔", value: $pollMs, formatter: pollFormatter, unit: "毫秒",
                                  help: "默认 10000 毫秒，范围 1000~60000。", fieldWidth: 70)
                            .onChange(of: pollMs) { _, value in
                                Preferences.setHomeLightPollMs(value)
                            }
                    }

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
                    TextField("搜索快捷指令", text: $query)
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
