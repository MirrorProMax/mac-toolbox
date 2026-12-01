import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 主菜单栏图标：唯一常驻图标。左键菜单、拖入文件展开收集容器。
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(adaptiveChanged),
            name: .toolboxAdaptiveCenterDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        // "toolbox" 并非所有 macOS 版本都提供，按优先级挑选可用符号，最后回退到文字。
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

        // 透明覆盖视图同时接管点击与拖放（NSStatusBarButton 本身无法可靠注册拖放）。
        let view = MenuBarDropTargetView(frame: button.bounds)
        view.autoresizingMask = [.width, .height]
        view.onClick = { [weak self] event in
            guard let self else { return }
            if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
                self.showMenu()
            } else {
                self.showMenu()
            }
        }
        view.onDragEnter = { [weak self] in
            guard let self else { return }
            self.dropState.isTargeted = true
            self.collector.show(anchor: button)
        }
        view.onDragExit = { [weak self] in
            self?.dropState.isTargeted = false
        }
        view.onDrop = { [weak self] urls in
            guard let self else { return }
            self.dropState.add(urls)
            self.collector.show(anchor: button)
        }
        button.addSubview(view)
        dropView = view
    }

    // MARK: - 菜单

    func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let title = NSMenuItem(title: "Mac 工具箱 · 功能一览", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        // 每项标题都带统一编号，与「设置」窗口中的编号一一对应。
        let reset = NSMenuItem(title: ToolboxFeature.windowReset.menuTitle,
                               action: #selector(resetWindow), keyEquivalent: "r")
        reset.target = self
        menu.addItem(reset)

        let adaptive = NSMenuItem(title: adaptiveTitle,
                                  action: #selector(toggleAdaptive), keyEquivalent: "")
        adaptive.target = self
        menu.addItem(adaptive)

        menu.addItem(.separator())

        let media = NSMenuItem(title: ToolboxFeature.mediaAssistant.menuTitle, action: nil, keyEquivalent: "")
        let mediaMenu = NSMenu()
        for item in MediaAssistantService.shared.menuItems() {
            item.target = MediaAssistantService.shared
            mediaMenu.addItem(item)
        }
        media.submenu = mediaMenu
        menu.addItem(media)

        let lock = NSMenuItem(title: ToolboxFeature.exitLock.menuTitle, action: nil, keyEquivalent: "")
        let lockMenu = NSMenu()
        for item in ExitLockService.shared.menuItems() {
            item.target = ExitLockService.shared
            lockMenu.addItem(item)
        }
        lock.submenu = lockMenu
        menu.addItem(lock)

        let pdf = NSMenuItem(title: ToolboxFeature.pdfWidthAlign.menuTitle + "（拖入文件）",
                             action: #selector(showFileDropHint), keyEquivalent: "")
        pdf.target = self
        menu.addItem(pdf)

        let safari = NSMenuItem(title: ToolboxFeature.safariImageSaver.menuTitle + " 说明",
                                action: #selector(showSafariGuide), keyEquivalent: "")
        safari.target = self
        menu.addItem(safari)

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

    private var adaptiveTitle: String {
        let base = ToolboxFeature.adaptiveCenter.menuTitle
        return Preferences.adaptiveCenter ? "✓ \(base)：开启（点此关闭）" : "\(base)：关闭（点此开启）"
    }

    // MARK: - Actions

    @objc private func resetWindow() {
        WindowManager.adjustCurrentWindow()
    }

    @objc private func toggleAdaptive() {
        Preferences.setAdaptiveCenter(!Preferences.adaptiveCenter)
        NotificationCenter.default.post(name: .toolboxAdaptiveCenterDidChange, object: nil)
    }

    @objc private func adaptiveChanged() {
        // 由 AppDelegate 负责增删独立图标，这里只刷新菜单（下次打开时读取最新值）。
        _ = adaptiveTitle
    }

    @objc private func showFileDropHint() {
        let alert = NSAlert()
        alert.messageText = ToolboxFeature.pdfWidthAlign.menuTitle
        alert.informativeText = "把 PDF 文件或文件夹拖到菜单栏上的工具箱图标，容器展开后选择「\(ToolboxFeature.pdfWidthAlign.name)」即可处理。"
        alert.addButton(withTitle: "知道了")
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc private func showSettings() {
        appDelegate?.showSettings()
    }

    @objc private func showAbout() {
        appDelegate?.showAbout()
    }

    @objc private func showSafariGuide() {
        let alert = NSAlert()
        alert.messageText = "Safari 图片保存扩展"
        alert.informativeText = "该功能是 Safari Web Extension，需单独构建并在 Safari 设置中启用：\n\n1. 进入 Modules/SafariImageSaver/OptionClickSaver\n2. 运行 bash build_without_xcode.sh\n3. 把生成的 App 拖入「应用程序」并打开一次\n4. Safari → 设置 → 扩展 → 勾选 Option Click Saver\n\n详见该模块 README。"
        alert.addButton(withTitle: "知道了")
        alert.alertStyle = .informational
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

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

extension Notification.Name {
    static let toolboxAdaptiveCenterDidChange = Notification.Name("ToolboxAdaptiveCenterDidChange")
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

    private func register() {
        registerForDraggedTypes([.fileURL])
    }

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
