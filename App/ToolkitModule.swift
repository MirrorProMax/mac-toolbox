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
    /// 左键点击图标执行的功能。
    let onClick: () -> Void
    /// 可选：图标的菜单。提供后左键改为弹菜单，onClick 不再直接触发。
    let menuProvider: (() -> NSMenu)?

    init(symbolName: String, toolTip: String,
         enabledKey: String? = nil, enabledDefault: Bool = true,
         changeNotification: Notification.Name? = nil,
         onClick: @escaping () -> Void,
         menuProvider: (() -> NSMenu)? = nil) {
        self.symbolName = symbolName
        self.toolTip = toolTip
        self.enabledKey = enabledKey
        self.enabledDefault = enabledDefault
        self.changeNotification = changeNotification
        self.onClick = onClick
        self.menuProvider = menuProvider
    }
}

/// 「浏览器扩展」能力的声明。宿主据此渲染统一的引导面板。
struct BrowserExtensionSpec {
    let browserName: String
    let extensionName: String
    let detail: String
    let steps: [String]
    /// 相对仓库根目录的模块路径，用于展示与复制。
    let modulePath: String
    /// 构建命令（在模块子目录内执行）。
    let buildCommand: String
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
protocol ToolkitModule: AnyObject {
    var code: String { get }
    var name: String { get }
    var symbolName: String { get }
    var summary: String { get }
    var capabilities: ModuleCapabilities { get }

    var menuSpec: MenuSpec? { get }
    var settingsSpec: SettingsSpec? { get }
    var fileHandlingSpec: FileHandlingSpec? { get }
    var statusItemSpec: StatusItemSpec? { get }
    var browserExtensionSpec: BrowserExtensionSpec? { get }
    var lifecycleSpec: LifecycleSpec? { get }
}

extension ToolkitModule {
    var menuSpec: MenuSpec? { nil }
    var settingsSpec: SettingsSpec? { nil }
    var fileHandlingSpec: FileHandlingSpec? { nil }
    var statusItemSpec: StatusItemSpec? { nil }
    var browserExtensionSpec: BrowserExtensionSpec? { nil }
    var lifecycleSpec: LifecycleSpec? { nil }
}

/// 模块注册表：由 build.sh 生成的 `GeneratedModules.swift` 填充。
/// App 层从这里取模块，不硬编码任何具体功能。
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    private(set) var modules: [ToolkitModule] = []

    private init() {}

    func install(_ modules: [ToolkitModule]) {
        self.modules = modules.sorted { $0.code < $1.code }
    }

    func module(withCode code: String) -> ToolkitModule? {
        modules.first { $0.code == code }
    }

    /// 宿主按能力取模块：菜单、设置、图标、文件、扩展、生命周期都走这里。
    /// 注意 OptionSet.contains 要求「包含传入的全部位」，只适合单一能力查询。
    func modules(with capability: ModuleCapabilities) -> [ToolkitModule] {
        modules.filter { $0.capabilities.contains(capability) }
    }

    /// 传入多项能力时取「拥有其中任意一项」的模块。
    /// OptionSet.contains([.a, .b]) 要求同时具备 a 和 b，不适合设置窗口这类
    /// 「有 .settings 或有 .browserExtension 就显示」的场景。
    func modules(withAny capabilities: ModuleCapabilities) -> [ToolkitModule] {
        modules.filter { !$0.capabilities.intersection(capabilities).isEmpty }
    }

    /// 汇总所有「文件处理」能力模块提供的功能，供拖放容器使用。
    func allFileFeatures() -> [FileFeature] {
        modules(with: .fileHandling).flatMap { $0.fileHandlingSpec?.features ?? [] }
    }
}
