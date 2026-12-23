import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 主菜单栏图标：唯一常驻图标。左键开设置窗口、右键弹功能菜单、拖入文件展开收集容器。
/// 本类不含任何具体功能，菜单项全部由各模块通过 ToolboxModule 协议贡献。
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem = {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "com.example.mactoolbox.statusitem.wrench"
        return item
    }()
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
    /// 全局拖拽会话监视：文件拖拽在任何地方开始时展开接收区域。
    private lazy var dragWatcher = DragSessionWatcher()
    private weak var appDelegate: ToolboxAppDelegate?

    init(appDelegate: ToolboxAppDelegate) {
        self.appDelegate = appDelegate
        super.init()
        configureButton()
        configureDragWatcher()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// 拖拽会话开始 → 在图标下方展开接收面板；会话结束 → 没收到文件就收起。
    private func configureDragWatcher() {
        dragWatcher.onSessionStart = { [weak self] in
            guard let self, Preferences.dropZoneAutoShow else { return }
            self.collector.show(anchor: self.statusItem.button)
        }
        dragWatcher.onSessionEnd = { [weak self] in
            guard let self else { return }
            // 鼠标已松开（文件落到任意位置或拖拽取消）：投放区一律收起。
            // 已收集的文件不清空，下次展开面板仍可继续选功能。
            self.collector.hide()
        }
        dragWatcher.start()
    }

    private func configureButton() {
        // 注册菜单 / 模块触发展开接收区域的入口（如点 #04）。
        DropZoneOpener.shared.show = { [weak self] in
            guard let self else { return }
            self.collector.show(anchor: self.statusItem.button)
        }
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
        let view = MenuBarDropTargetView(frame: button.bounds)
        view.autoresizingMask = [.width, .height]
        // 左键三态切换设置窗口（见 ToolboxAppDelegate.toggleSettings）；右键才是功能菜单。
        view.onClick = { [weak self] event in
            if event.type == .rightMouseDown {
                self?.showMenu()
            } else {
                self?.appDelegate?.toggleSettings()
            }
        }
        view.onDragEnter = { [weak self] in
            guard let self else { return }
            self.dropState.isTargeted = true
            self.collector.show(anchor: button)
        }
        view.onDragExit = { [weak self] in self?.dropState.isTargeted = false }
        view.onDrop = { [weak self] urls in
            guard let self else { return }
            self.dropState.add(urls)
            // 松手投放后立即收起，不再停留在展开列表等待选功能。
            self.collector.hide()
        }
        button.addSubview(view)
        dropView = view
    }

    // MARK: - 菜单（由模块注册表生成）

    func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let title = NSMenuItem(title: "功能一览", action: nil, keyEquivalent: "")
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
            } else if module.capabilities.contains(.fileHandling) {
                // 文件处理类模块（如 #04）：点它直接展开图标下方的文件接收区域。
                let item = NSMenuItem(title: "\(module.displayCode)  \(module.name) · 拖入文件…",
                                      action: #selector(showDropZone), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            } else {
                let item = NSMenuItem(title: "\(module.displayCode)  \(module.name) · 设置…",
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
    @objc private func showDropZone() { DropZoneOpener.shared.show?() }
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
        alert.addButton(withTitle: "关闭")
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

/// 全局拖拽会话监视：让「接收区域」在拖动文件的那一刻就出现在图标下方，
/// 而不是要求用户把文件精确命中菜单栏小图标。
///
/// 原理（2026-12-07 实测修正）：macOS 拖拽会话使用独立的 drag pasteboard——
/// 会话开始时 `changeCount` 递增且类型含 fileURL；**会话结束后 changeCount 不归零、
/// 内容也不清空**（空闲实测 count=2 且残留上次拖拽的 fileURL 类型），所以「结束」
/// 不能靠 count==0 判断。会话全程按着左键，改用 `NSEvent.pressedMouseButtons`
/// 的左键硬件状态判会话起止（与 #01-1 自适应居中同一套判据）；changeCount 仅用于
/// 发现新会话开始。低频轮询无侵入感知，不拦截任何事件。
private final class DragSessionWatcher {
    private var timer: Timer?
    private var lastChangeCount = 0
    /// 已确认处于文件拖拽会话中（count 变化 + 左键按着 + 类型含文件）。
    private var sessionActive = false
    var onSessionStart: (() -> Void)?
    var onSessionEnd: (() -> Void)?

    func start() {
        guard timer == nil else { return }
        // 启动时先记录基线：空闲时 changeCount 不为 0（残留上次拖拽），
        // 不记录会导致启动首轮 tick 就误报一次会话开始。
        lastChangeCount = NSPasteboard(name: .drag).changeCount
        // 必须加进 .common mode：文件拖拽期间主 RunLoop 处于 eventTracking mode，
        // 默认 mode 下的 timer 会停摆，恰好错过整个拖拽会话（本类的全部意义所在）。
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let pasteboard = NSPasteboard(name: .drag)
        let count = pasteboard.changeCount
        let buttonDown = (NSEvent.pressedMouseButtons & 1) != 0

        if count != lastChangeCount {
            lastChangeCount = count
            if buttonDown {
                // 只对文件拖拽展开；拖文本 / 图片等不干扰。
                let hasFile = pasteboard.types?.contains {
                    $0 == .fileURL || $0.rawValue == "NSFilenamesPboardType"
                } ?? false
                if hasFile {
                    sessionActive = true
                    onSessionStart?()
                }
            }
            // count 变化但左键已松开：一次极快的拖拽在两次 tick 之间开始并结束，
            // 不展开（面板此刻不该出现）；sessionActive 本来就是 false，无需处理。
        }

        // 松手 = 会话结束（落到任意位置 / Esc 取消 / 极快拖拽收尾）。
        if sessionActive && !buttonDown {
            sessionActive = false
            onSessionEnd?()
        }
    }
}
