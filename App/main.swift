import AppKit

let app = NSApplication.shared
let delegate = ToolboxAppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // 菜单栏 App：不显示 Dock 图标
app.run()
