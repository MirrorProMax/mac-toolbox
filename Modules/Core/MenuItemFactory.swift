import AppKit

/// 菜单项构造快捷键，消除各模块重复的 item(...) / 信息行样板代码。
extension NSMenuItem {
    /// 可点击的菜单项：绑定 target，空快捷键。
    static func action(_ title: String, target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        return item
    }

    /// 开关型菜单项：勾选统一走 `NSMenuItem.state`（显示在菜单最左侧）。
    /// 标题只写「已开启 / 已关闭」，**禁止在标题里手打 ✓**，否则勾选位置会和别的模块不一致。
    static func toggle(_ title: String, isOn: Bool, target: AnyObject, action: Selector,
                       toolTip: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.state = isOn ? .on : .off
        item.target = target
        if let toolTip { item.toolTip = toolTip }
        return item
    }

    /// 不可点击的说明 / 状态行。
    static func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
