import Foundation

/// 07 Safari 图片保存模块。能力：浏览器扩展。
/// App 不把它当普通功能接入，而是由宿主的 BrowserExtensionPane 按 spec 渲染引导面板。
final class SafariModule: ToolkitModule {
    let code = "05"
    let name = "Safari 图片保存"
    let symbolName = "puzzlepiece.extension"
    let summary = "Safari 扩展：Option+单击图片直接保存，已随工具箱内置，去 Safari 启用即可。"
    let capabilities: ModuleCapabilities = [.browserExtension]

    let browserExtensionSpec: BrowserExtensionSpec? = BrowserExtensionSpec(
        detail: "扩展已随工具箱安装，首次使用需在 Safari 中允许。",
        steps: [
            "Safari › 设置 › 高级 › 勾选「显示网页开发者功能」",
            "Safari › 设置 › 开发者 › 勾选「允许未签名扩展」（退出 Safari 后需重新勾选）",
            "Safari › 设置 › 扩展 › 勾选「SafariExtension」",
            "按住 Option 点按图片保存"
        ],
        embeddedPath: "Mac 工具箱.app/Contents/PlugIns/SafariExtension.appex"
    )
}
