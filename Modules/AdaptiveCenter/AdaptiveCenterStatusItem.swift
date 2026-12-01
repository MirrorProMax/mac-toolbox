import AppKit

/// 02 的独立菜单栏图标：仅在自适应居中开启时存在，左键点击直接复位当前窗口，不带菜单。
final class AdaptiveCenterStatusItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    init() {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if let image = NSImage(systemSymbolName: "circle.grid.2x2", accessibilityDescription: "自适应居中")?
            .withSymbolConfiguration(config) {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "居中"
        }
        item.button?.toolTip = "自适应居中已开启 · 点击复位当前窗口"
        item.button?.sendAction(on: [.leftMouseUp])
        item.button?.target = self
        item.button?.action = #selector(resetWindow)
    }

    @objc private func resetWindow() {
        WindowManager.adjustCurrentWindow()
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(item)
    }
}
