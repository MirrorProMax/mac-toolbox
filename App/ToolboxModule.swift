import AppKit
import SwiftUI

// MARK: - 能力契约
//
// 模块通过 capabilities 声明「我会怎样影响 App」，App 宿主只按能力接入，
// 不认识任何具体模块。一个模块可以同时声明多项能力（复合模块），
// 例如「独立菜单栏图标 + 接收文件」。

/// 模块可影响宿主的方式。新增能力时在这里加一项并在宿主侧补一个消费者。
struct ModuleCapabilities: OptionSet {
    let rawValue: Int

    /// 在工具箱主菜单贡献菜单项。
    static let menu = ModuleCapabilities(rawValue: 1 << 0)
    /// 在总设置窗口贡献设置面板。
    static let settings = ModuleCapabilities(rawValue: 1 << 1)
    /// 接收拖入工具箱图标的文件并处理。
    static let fileHandling = ModuleCapabilities(rawValue: 1 << 2)
    /// 开启时在菜单栏生成带功能的独立图标。
    static let statusItem = ModuleCapabilities(rawValue: 1 << 3)
    /// 以浏览器扩展形态存在，由宿主提供引导入口。
    static let browserExtension = ModuleCapabilities(rawValue: 1 << 4)
    /// 需要在 App 启动 / 退出时执行动作。
    static let lifecycle = ModuleCapabilities(rawValue: 1 << 5)
}

/// 「独立菜单栏图标」能力的声明。图标由宿主的 StatusItemManager 统一创建 / 移除。
struct StatusItemSpec {
    let symbolName: String
    let toolTip: String
    /// 开关键：nil 表示常驻；非 nil 时按 UserDefaults 布尔值决定是否显示。
    let enabledKey: String?
    /// 键未写入时的默认开关值。
    let enabledDefault: Bool
    /// 开关变化通知，宿主监听后即时刷新图标。
    let changeNotification: Notification.Name?
    /// 动态图标提供者：非 nil 时宿主按 refreshInterval 定时调用它更新图标图像
    /// （#07 的四个圆环用它）。参数是菜单栏按钮的 effectiveAppearance——
    /// 菜单栏可能在系统浅色模式下因深色壁纸自动变暗，与 NSApp 外观不一致，
    /// 必须用按钮自己的外观来选前景色。返回 nil 表示本轮保持原图。
    let imageProvider: ((NSAppearance?) -> NSImage?)?
    /// 动态刷新间隔（秒）。仅在 imageProvider 非 nil 时生效；
    /// 同一个模块的多个动态图标共用宿主的一个定时器，取其中最小间隔。
    let refreshInterval: TimeInterval
    /// 左键点击图标执行的功能。需要以按钮为锚点弹 popover 时用 onAnchorClick。
    let onClick: (() -> Void)?
    let onAnchorClick: ((NSView) -> Void)?
    /// 右键行为；nil 时由宿主统一弹该模块设置浮窗。
    let onRightClick: (() -> Void)?
    /// 无障碍标签（不显示为界面文案），供系统朗读与自动化识别。
    let accessibilityLabel: String?
    /// 菜单栏位置记忆名；nil 时由宿主按 spec key 生成稳定名。
    let autosaveName: String?

    init(symbolName: String, toolTip: String = "",
         enabledKey: String? = nil, enabledDefault: Bool = true,
         changeNotification: Notification.Name? = nil,
         imageProvider: ((NSAppearance?) -> NSImage?)? = nil,
         refreshInterval: TimeInterval = 1.0,
         onClick: (() -> Void)? = nil,
         onAnchorClick: ((NSView) -> Void)? = nil,
         onRightClick: (() -> Void)? = nil,
         accessibilityLabel: String? = nil,
         autosaveName: String? = nil) {
        self.symbolName = symbolName
        self.toolTip = toolTip
        self.enabledKey = enabledKey
        self.enabledDefault = enabledDefault
        self.changeNotification = changeNotification
        self.imageProvider = imageProvider
        self.refreshInterval = refreshInterval
        self.onClick = onClick
        self.onAnchorClick = onAnchorClick
        self.onRightClick = onRightClick
        self.accessibilityLabel = accessibilityLabel
        self.autosaveName = autosaveName
    }
}

/// 「浏览器扩展」能力的声明。宿主据此渲染统一的引导面板。
struct BrowserExtensionSpec {
    let detail: String
    let steps: [String]
    /// 扩展内嵌在容器 App 里的路径（仅展示用）。
    let embeddedPath: String
}

/// 菜单能力的实现入口。闭包按宿主约定在打开菜单时调用。
struct MenuSpec {
    let items: () -> [NSMenuItem]
}

/// 设置能力的实现入口。
struct SettingsSpec {
    let view: () -> AnyView?
}

/// 文件处理能力的实现入口。
struct FileHandlingSpec {
    let features: [FileFeature]
}

/// 生命周期能力的实现入口。
struct LifecycleSpec {
    let start: () -> Void
    let stop: () -> Void
}

// MARK: - 模块契约

/// 功能模块只需描述身份 + 能力集合 + 各能力的实现入口。
/// 所有能力默认关闭，模块声明哪项就实现哪项。
protocol ToolboxModule: AnyObject {
    var code: String { get }
    var name: String { get }
    var symbolName: String { get }
    var summary: String { get }
    var capabilities: ModuleCapabilities { get }

    var menuSpec: MenuSpec? { get }
    var settingsSpec: SettingsSpec? { get }
    var fileHandlingSpec: FileHandlingSpec? { get }
    var statusItemSpec: StatusItemSpec? { get }
    /// 一个模块声明多个独立图标。默认把 `statusItemSpec` 包成单元素数组，
    /// 因此单图标模块（#01）只需实现旧字段；#07 的四个圆环由此字段声明。
    var statusItemSpecs: [StatusItemSpec] { get }
    var browserExtensionSpec: BrowserExtensionSpec? { get }
    var lifecycleSpec: LifecycleSpec? { get }
}

extension ToolboxModule {
    /// 对外展示的编号，统一带 # 前缀（如 #01-1）。内部 code 仍是纯数字，用于排序与存储。
    var displayCode: String { "#\(code)" }

    var menuSpec: MenuSpec? { nil }
    var settingsSpec: SettingsSpec? { nil }
    var fileHandlingSpec: FileHandlingSpec? { nil }
    var statusItemSpec: StatusItemSpec? { nil }
    /// 默认实现：旧的单图标字段包成数组。模块只有实现 `statusItemSpecs` 时才走多图标。
    var statusItemSpecs: [StatusItemSpec] { statusItemSpec.map { [$0] } ?? [] }
    var browserExtensionSpec: BrowserExtensionSpec? { nil }
    var lifecycleSpec: LifecycleSpec? { nil }
}

/// 模块注册表：由 build.sh 生成的 `GeneratedModules.swift` 填充。
/// App 层从这里取模块，不硬编码任何具体功能。
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    private(set) var modules: [ToolboxModule] = []

    private init() {}

    func install(_ modules: [ToolboxModule]) {
        self.modules = modules.sorted { $0.code < $1.code }
    }

    /// 宿主按能力取模块：菜单、设置、图标、文件、扩展、生命周期都走这里。
    /// 用交集判断「拥有其中任意一项」——不能用 contains，它对多值要求全部具备。
    /// 单能力传入时两种语义等价。
    func modules(with capabilities: ModuleCapabilities) -> [ToolboxModule] {
        modules.filter { !$0.capabilities.intersection(capabilities).isEmpty }
    }

    /// 汇总所有「文件处理」能力模块提供的功能，供拖放容器使用。
    func allFileFeatures() -> [FileFeature] {
        modules(with: .fileHandling).flatMap { $0.fileHandlingSpec?.features ?? [] }
    }
}
