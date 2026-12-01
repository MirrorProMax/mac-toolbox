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

        if let menu = spec.menuProvider?() {
            item.menu = menu
        } else {
            let target = StatusItemTarget(spec: spec)
            targets[module.code] = target
            item.button?.sendAction(on: [.leftMouseUp])
            item.button?.target = target
            item.button?.action = #selector(StatusItemTarget.performClick)
        }
    }
}

/// 独立图标的 action target。必须强引用，否则 NSMenuItem / NSStatusBarButton 只做弱引用。
private final class StatusItemTarget: NSObject {
    private let spec: StatusItemSpec
    init(spec: StatusItemSpec) { self.spec = spec }
    @objc func performClick() { spec.onClick() }
}
