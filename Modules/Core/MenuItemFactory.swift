import AppKit

/// 菜单项构造快捷键，消除各模块重复的 item(...) / 信息行样板代码。
extension NSMenuItem {
    /// 可点击的菜单项：绑定 target，空快捷键。
    static func action(_ title: String, target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        return item
    }

    /// 不可点击的说明 / 状态行。
    static func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
