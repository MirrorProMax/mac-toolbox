import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 主菜单栏图标：唯一常驻图标。左键菜单、拖入文件展开收集容器。
/// 本类不含任何具体功能，菜单项全部由各模块通过 ToolkitModule 协议贡献。
final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let dropState = DropCollectorState()
    private lazy var collector = DropCollectorPanel(
        state: dropState,
        onChoose: { [weak self] feature, urls in
            self?.run(feature: feature, urls: urls)
        },
        onDismiss: { [weak self] in
            self?.dropState.clear()
        }
    )
    private var dropView: MenuBarDropTargetView?
    private weak var appDelegate: ToolkitAppDelegate?

    init(appDelegate: ToolkitAppDelegate) {
        self.appDelegate = appDelegate
        super.init()
        configureButton()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        let candidates = ["wrench.and.screwdriver", "square.stack.3d.up", "square.grid.2x2"]
        var chosen: NSImage?
        for name in candidates {
            if let image = NSImage(systemSymbolName: name, accessibilityDescription: "Mac 工具箱")?
                .withSymbolConfiguration(config) {
                chosen = image
                break
            }
        }
        if let image = chosen {
            image.isTemplate = true
            button.image = image
        } else {
            button.title = "工具箱"
        }
        button.toolTip = "Mac 工具箱 — 点击打开功能菜单，拖入文件选择功能"

        let view = MenuBarDropTargetView(frame: button.bounds)
        view.autoresizingMask = [.width, .height]
        view.onClick = { [weak self] _ in self?.showMenu() }
        view.onDragEnter = { [weak self] in
            guard let self else { return }
            self.dropState.isTargeted = true
            self.collector.show(anchor: button)
        }
        view.onDragExit = { [weak self] in self?.dropState.isTargeted = false }
        view.onDrop = { [weak self] urls in
            guard let self else { return }
            self.dropState.add(urls)
            self.collector.show(anchor: button)
        }
        button.addSubview(view)
        dropView = view
    }

    // MARK: - 菜单（由模块注册表生成）

    func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let title = NSMenuItem(title: "Mac 工具箱 · 功能一览", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        // 全部模块都在菜单里露面：有 menuSpec 的展开自身功能项，没有的（如文件处理、
        // 浏览器扩展）给一条「打开设置…」，点开即可在设置窗口里用。宿主统一加编号。
        for module in ModuleRegistry.shared.modules {
            if let items = module.menuSpec?.items(), !items.isEmpty {
                if items.count == 1 {
                    let wrapped = items[0]
                    wrapped.title = "\(module.displayCode)  \(wrapped.title)"
                    menu.addItem(wrapped)
                } else {
                    let parent = NSMenuItem(title: "\(module.displayCode)  \(module.name)", action: nil, keyEquivalent: "")
                    let sub = NSMenu()
                    for item in items { sub.addItem(item) }
                    parent.submenu = sub
                    menu.addItem(parent)
                }
            } else {
                let item = NSMenuItem(title: "\(module.displayCode)  \(module.name) · 打开设置…",
                                      action: #selector(showSettings), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let about = NSMenuItem(title: "关于 Mac 工具箱", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        if let button = statusItem.button {
            let point = NSPoint(x: 0, y: button.bounds.height + 4)
            menu.popUp(positioning: nil, at: point, in: button)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    @objc private func showSettings() { appDelegate?.showSettings() }
    @objc private func showAbout() { appDelegate?.showAbout() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func run(feature: FileFeature, urls: [URL]) {
        collector.hide()
        feature.run(urls) { [weak self] result in
            self?.showResult(result)
        }
    }

    private func showResult(_ result: FileFeatureResult) {
        let alert = NSAlert()
        alert.messageText = result.title
        alert.informativeText = result.message
        alert.alertStyle = result.isError ? .warning : .informational
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }
}

/// 覆盖在菜单栏按钮上的透明视图：负责点击与文件拖放。
private final class MenuBarDropTargetView: NSView {
    var onClick: ((NSEvent) -> Void)?
    var onDragEnter: (() -> Void)?
    var onDragExit: (() -> Void)?
    var onDrop: (([URL]) -> Void)?

    override func awakeFromNib() { super.awakeFromNib(); register() }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        register()
    }
    required init?(coder: NSCoder) { super.init(coder: coder); register() }

    private func register() { registerForDraggedTypes([.fileURL]) }

    override func mouseDown(with event: NSEvent) { onClick?(event) }
    override func rightMouseDown(with event: NSEvent) { onClick?(event) }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        onDragEnter?()
        return .copy
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onDragExit?() }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        var urls: [URL] = []
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.forEach { obj in
            if let url = obj as? URL { urls.append(url) }
        }
        if !urls.isEmpty { onDrop?(urls) }
        return true
    }
}
