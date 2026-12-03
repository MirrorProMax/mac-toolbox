import AppKit

/// 宿主级「独立菜单栏图标」管理器。
///
/// 模块只声明 StatusItemSpec，不直接持有 NSStatusItem。本类负责创建、配置、
/// 按开关键显示/移除所有独立图标。这样「模块怎样影响菜单栏」完全由 App 层定义，
/// 复合模块（图标 + 文件处理等）也只需多声明一项能力。
final class StatusItemManager {
    private var items: [String: NSStatusItem] = [:]       // key = module.code
    private var targets: [String: StatusItemTarget] = [:] // 强引用 action target
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshAll() })
    }

    deinit { removeObservers() }

    func start() {
        let center = NotificationCenter.default
        for module in ModuleRegistry.shared.modules(with: .statusItem) {
            guard let spec = module.statusItemSpec else { continue }
            if let note = spec.changeNotification {
                observers.append(center.addObserver(
                    forName: note, object: nil, queue: .main
                ) { [weak self] _ in self?.refresh(module) })
            }
            refresh(module)
        }
    }

    func stop() {
        for (code, item) in items {
            NSStatusBar.system.removeStatusItem(item)
            targets.removeValue(forKey: code)
        }
        items.removeAll()
        removeObservers()
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    private func refreshAll() {
        for module in ModuleRegistry.shared.modules(with: .statusItem) {
            refresh(module)
        }
    }

    private func refresh(_ module: ToolkitModule) {
        guard let spec = module.statusItemSpec else { return }

        let enabled: Bool
        if let key = spec.enabledKey {
            if UserDefaults.standard.object(forKey: key) == nil {
                enabled = spec.enabledDefault
            } else {
                enabled = UserDefaults.standard.bool(forKey: key)
            }
        } else {
            enabled = true
        }

        if enabled {
            if items[module.code] == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                configure(item, with: spec, module: module)
                items[module.code] = item
            }
        } else if let item = items.removeValue(forKey: module.code) {
            NSStatusBar.system.removeStatusItem(item)
            targets.removeValue(forKey: module.code)
        }
    }

    private func configure(_ item: NSStatusItem, with spec: StatusItemSpec, module: ToolkitModule) {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if let image = NSImage(systemSymbolName: spec.symbolName, accessibilityDescription: module.name)?
            .withSymbolConfiguration(config) {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = module.name
        }
        item.button?.toolTip = spec.toolTip

        let target = StatusItemTarget(spec: spec)
        targets[module.code] = target
        item.button?.sendAction(on: [.leftMouseUp])
        item.button?.target = target
        item.button?.action = #selector(StatusItemTarget.performClick)

        // 透明覆盖层区分左右键：左键仍执行图标功能，右键弹出该模块的设置浮窗。
        // 不修改 StatusItemSpec 契约——宿主按「有 settings 能力」统一处理。
        if let button = item.button, module.capabilities.contains(.settings) {
            let view = StatusItemClickView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.onLeftClick = { spec.onClick() }
            view.onRightClick = {
                NotificationCenter.default.post(name: .toolboxQuickSettingsRequest,
                                                object: module.code)
            }
            button.addSubview(view)
        }
    }
}

extension Notification.Name {
    /// object = 模块 code；宿主收到后弹出该模块的独立设置浮窗。
    static let toolboxQuickSettingsRequest = Notification.Name("toolboxQuickSettingsRequest")
}

/// 覆盖在状态图标按钮上的透明视图：左键转发功能，右键请求设置浮窗。
private final class StatusItemClickView: NSView {
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) { onLeftClick?() }
    override func rightMouseDown(with event: NSEvent) { onRightClick?() }
}

/// 独立图标的 action target。必须强引用，否则 NSMenuItem / NSStatusBarButton 只做弱引用。
private final class StatusItemTarget: NSObject {
    private let spec: StatusItemSpec
    init(spec: StatusItemSpec) { self.spec = spec }
    @objc func performClick() { spec.onClick() }
}
