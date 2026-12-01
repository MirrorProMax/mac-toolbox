import AppKit
import SwiftUI

/// 06 Safari 图片保存模块。Safari Web Extension 无法并入菜单栏 App，仅提供引导。
final class SafariModule: ToolkitModule {
    let code = "06"
    let name = "Safari 图片保存"
    let symbolName = "puzzlepiece.extension"
    let summary = "Safari 扩展：Option+单击图片直接保存。需单独构建并在 Safari 中启用。"

    func menuItems() -> [NSMenuItem] {
        let item = NSMenuItem(title: "Safari 图片保存扩展说明", action: #selector(showGuide), keyEquivalent: "")
        item.target = self
        return [item]
    }

    func settingsView() -> AnyView? {
        AnyView(SafariSettings())
    }

    @objc private func showGuide() {
        let alert = NSAlert()
        alert.messageText = "06 Safari 图片保存扩展"
        alert.informativeText = "该功能是 Safari Web Extension，需单独构建并在 Safari 设置中启用：\n\n1. 进入 Modules/SafariImageSaver/OptionClickSaver\n2. 运行 bash build_without_xcode.sh\n3. 把生成的 App 拖入「应用程序」并打开一次\n4. Safari → 设置 → 扩展 → 勾选 Option Click Saver\n\n详见该模块 README。"
        alert.addButton(withTitle: "知道了")
        alert.alertStyle = .informational
        alert.runModal()
    }
}

private struct SafariSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Safari 图片保存是 Safari Web Extension，无法并入菜单栏 App，需单独构建并在 Safari 中启用。")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("1. 进入 Modules/SafariImageSaver/OptionClickSaver")
                Text("2. 运行 bash build_without_xcode.sh")
                Text("3. 把生成的 App 拖入「应用程序」并打开一次")
                Text("4. Safari › 设置 › 扩展 › 勾选 Option Click Saver")
            }.font(.callout)
            Spacer()
        }
    }
}
