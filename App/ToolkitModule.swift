import AppKit
import SwiftUI

/// 功能模块的统一契约。App 宿主只依赖本协议，不 import 任何具体模块。
///
/// 新增功能 = 新建一个 `Modules/<名字>/` 目录，写好 `manifest.json`，
/// 让模块类实现本协议的四个能力（菜单 / 设置 / 文件功能 / 生命周期），
/// build.sh 会自动发现并注册，App 层代码无需改动。
protocol ToolkitModule: AnyObject {
    /// 两位编号，如 "01"。与 manifest.json 中的 code 一致。
    var code: String { get }
    /// 功能名称。
    var name: String { get }
    /// 菜单与设置里显示的 SF Symbol 名。
    var symbolName: String { get }
    /// 一句话说明，显示在设置窗口右侧。
    var summary: String { get }

    /// 工具箱菜单里贡献的项（不含编号标题，宿主统一加编号）。
    func menuItems() -> [NSMenuItem]

    /// 设置窗口右侧的面板；返回 nil 表示该模块没有设置项。
    func settingsView() -> AnyView?

    /// 该模块支持处理的文件类型；空数组表示不接收拖放文件。
    func fileFeatures() -> [FileFeature]

    /// 模块随 App 启动 / 退出。图标、监听器等自有资源由模块自行管理。
    func start()
    func stop()
}

// 多数模块不需要全部能力，提供默认空实现，模块只覆写自己需要的部分。
extension ToolkitModule {
    func menuItems() -> [NSMenuItem] { [] }
    func settingsView() -> AnyView? { nil }
    func fileFeatures() -> [FileFeature] { [] }
    func start() {}
    func stop() {}
}

/// 模块注册表：由 build.sh 生成的 `GeneratedModules.swift` 填充。
/// App 层从这里取模块，不硬编码任何具体功能。
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    private(set) var modules: [ToolkitModule] = []

    private init() {}

    /// 由 GeneratedModules.install(into:) 在启动时调用一次。
    func install(_ modules: [ToolkitModule]) {
        self.modules = modules.sorted { $0.code < $1.code }
    }

    func module(withCode code: String) -> ToolkitModule? {
        modules.first { $0.code == code }
    }

    /// 汇总所有模块的文件功能，供拖放容器使用。
    func allFileFeatures() -> [FileFeature] {
        modules.flatMap { $0.fileFeatures() }
    }
}
