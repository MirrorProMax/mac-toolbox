import AppKit
import UniformTypeIdentifiers

/// 复合菜单栏组中的单个子项。所有子项共享同一个 NSStatusItem。
struct MenuBarSlot {
    let key: String
    /// 已渲染好的图像（动态圆环）或 SF Symbol 名（模板图，按菜单栏外观着色）。
    var image: NSImage?
    var symbolName: String?
    var accessibilityLabel: String?
    var onLeftClick: ((NSView) -> Void)?
    var onRightClick: (() -> Void)?
}

struct MenuBarDragHandlers {
    var onDragEnter: (() -> Void)?
    var onDragExit: (() -> Void)?
    var onDrop: (([URL]) -> Void)?
}

/// 整个工具箱在菜单栏只占一个 NSStatusItem：内部按模块编号升序排布多个子项，
/// 最右是工具箱主图标。系统只看到一个图标，⌘ 拖动必然整组移动，其他 App 的图标
/// 不可能插进中间；子项仍各自保留左键 / 右键 / 显隐 / 动态图像。
final class MenuBarGroupView: NSView {
    static let slotWidth: CGFloat = 26
    static let defaultHeight: CGFloat = 24

    private var slots: [MenuBarSlot] = []
    private var slotViews: [String: MenuBarSlotView] = [:]
    private var drag = MenuBarDragHandlers()

    var totalWidth: CGFloat { CGFloat(slots.count) * Self.slotWidth }
    var anchor: NSView { self }

    override var intrinsicContentSize: NSSize {
        NSSize(width: totalWidth, height: Self.defaultHeight)
    }

    /// 主图标的锚点（弹功能菜单 / 接收面板用）。
    func mainAnchor() -> NSView? { slotViews["main"] }

    func update(slots newSlots: [MenuBarSlot], drag: MenuBarDragHandlers) {
        slots = newSlots
        self.drag = drag

        let validKeys = Set(newSlots.map(\.key))
        for (key, view) in slotViews where !validKeys.contains(key) {
            view.removeFromSuperview()
            slotViews.removeValue(forKey: key)
        }

        for (index, slot) in newSlots.enumerated() {
            let view: MenuBarSlotView
            if let existing = slotViews[slot.key] {
                view = existing
            } else {
                view = MenuBarSlotView()
                view.group = self
                addSubview(view)
                slotViews[slot.key] = view
            }
            view.configure(slot: slot, drag: drag)
            view.frame = NSRect(x: CGFloat(index) * Self.slotWidth, y: 0,
                                width: Self.slotWidth, height: bounds.height)
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// 动态图标只换图，不重建视图（避免闪烁与 hover 丢失）。
    func setImage(_ image: NSImage, for key: String) {
        slotViews[key]?.setImage(image)
    }

    override func layout() {
        super.layout()
        for (index, slot) in slots.enumerated() {
            guard let view = slotViews[slot.key] else { continue }
            view.frame = NSRect(x: CGFloat(index) * Self.slotWidth, y: 0,
                                width: Self.slotWidth, height: bounds.height)
        }
    }

    // MARK: - 鼠标分发

    /// ⚠️ NSStatusBarButton 会把传给 subview 的 `event.locationInWindow` 改写成固定点，
    /// 因此不能用 hit-test 或事件坐标判断点了哪一格，必须用真实全局鼠标位置。
    private func slotIndex(fromMouseLocation loc: NSPoint) -> Int? {
        guard let window else { return nil }
        let origin = window.convertToScreen(convert(bounds, to: nil)).origin
        let x = loc.x - origin.x
        guard x >= 0, x < totalWidth else { return nil }
        let index = Int(x / Self.slotWidth)
        return index < slots.count ? index : nil
    }

    func dispatchLeftClick() {
        guard let index = slotIndex(fromMouseLocation: NSEvent.mouseLocation) else { return }
        let slot = slots[index]
        slot.onLeftClick?(slotViews[slot.key] ?? self)
    }

    func dispatchRightClick() {
        guard let index = slotIndex(fromMouseLocation: NSEvent.mouseLocation) else { return }
        slots[index].onRightClick?()
    }

    func dispatchHover() {
        let index = slotIndex(fromMouseLocation: NSEvent.mouseLocation)
        for (i, slot) in slots.enumerated() {
            slotViews[slot.key]?.isHovered = (i == index)
        }
    }

    // MARK: - 外观

    /// 菜单栏浅色模式下可能因深色壁纸自动变暗，必须用视图自己的 effectiveAppearance 选前景色。
    static func foreground(for appearance: NSAppearance?) -> NSColor {
        let resolved = appearance ?? NSApp.effectiveAppearance
        return resolved.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
    }

    /// 把 SF Symbol 模板图按当前菜单栏前景色染色。
    static func tintedTemplate(_ image: NSImage, color: NSColor) -> NSImage {
        guard image.isTemplate else { return image }
        let copy = image.copy() as! NSImage
        copy.isTemplate = false
        let size = copy.size
        let result = NSImage(size: size)
        result.lockFocus()
        copy.draw(in: NSRect(origin: .zero, size: size))
        color.setFill()
        NSRect(origin: .zero, size: size).fill(using: .sourceIn)
        result.unlockFocus()
        return result
    }
}

/// 单个子项视图：绘制图标、悬停高亮，把点击交给 MenuBarGroupView 按真实鼠标坐标分发。
private final class MenuBarSlotView: NSView {
    weak var group: MenuBarGroupView?
    private var image: NSImage?
    private var symbolName: String?
    private var drag = MenuBarDragHandlers()
    private var tracking: NSTrackingArea?
    var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    func configure(slot: MenuBarSlot, drag: MenuBarDragHandlers) {
        self.symbolName = slot.symbolName
        self.image = slot.image
        self.drag = drag
        setAccessibilityLabel(slot.accessibilityLabel)
        needsDisplay = true
    }

    func setImage(_ image: NSImage) {
        guard self.image !== image else { return }
        self.image = image
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { group?.dispatchHover() }
    override func mouseMoved(with event: NSEvent) { group?.dispatchHover() }
    override func mouseExited(with event: NSEvent) { group?.dispatchHover() }

    override func mouseDown(with event: NSEvent) {
        // ⌘ 拖动是系统整组移动菜单栏图标的手势，不触发子项点击。
        if event.modifierFlags.contains(.command) {
            super.mouseDown(with: event)
            return
        }
        group?.dispatchLeftClick()
    }

    override func rightMouseDown(with event: NSEvent) { group?.dispatchRightClick() }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            MenuBarGroupView.foreground(for: effectiveAppearance).withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2),
                         xRadius: 4, yRadius: 4).fill()
        }
        guard let image else { return }
        let resolved: NSImage
        if symbolName != nil {
            resolved = MenuBarGroupView.tintedTemplate(
                image, color: MenuBarGroupView.foreground(for: effectiveAppearance))
        } else {
            resolved = image
        }
        let size = resolved.size
        let rect = NSRect(x: (bounds.width - size.width) / 2,
                          y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        resolved.draw(in: rect)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        drag.onDragEnter?()
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { drag.onDragExit?() }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        var urls: [URL] = []
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.forEach { obj in
            if let url = obj as? URL { urls.append(url) }
        }
        if !urls.isEmpty { drag.onDrop?(urls) }
        return true
    }
}
