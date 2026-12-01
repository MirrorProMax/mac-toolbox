import Foundation

/// 06 Safari 图片保存模块。能力：浏览器扩展。
/// App 不把它当普通功能接入，而是由宿主的 BrowserExtensionPane 按 spec 渲染引导面板。
final class SafariModule: ToolkitModule {
    let code = "06"
    let name = "Safari 图片保存"
    let symbolName = "puzzlepiece.extension"
    let summary = "Safari 扩展：Option+单击图片直接保存，需单独构建启用。"
    let capabilities: ModuleCapabilities = [.browserExtension]

    let browserExtensionSpec: BrowserExtensionSpec? = BrowserExtensionSpec(
        browserName: "Safari",
        extensionName: "Option Click Saver",
        detail: "Safari 图片保存是 Safari Web Extension，无法并入菜单栏 App，需单独构建并在 Safari 中启用。",
        steps: [
            "进入 Modules/SafariImageSaver/OptionClickSaver",
            "运行 bash build_without_xcode.sh",
            "把生成的 App 拖入「应用程序」并打开一次",
            "Safari › 设置 › 扩展 › 勾选 Option Click Saver"
        ],
        modulePath: "Modules/SafariImageSaver/OptionClickSaver",
        buildCommand: "bash build_without_xcode.sh"
    )
}
