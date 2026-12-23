import AppKit

/// 宿主级「独立菜单栏图标」管理器。
///
/// 模块只声明 StatusItemSpec，不直接持有 NSStatusItem。本类负责创建、配置、
/// 按开关键显示/移除所有独立图标。这样「模块怎样影响菜单栏」完全由 App 层定义，
/// 复合模块（图标 + 文件处理等）也只需多声明一项能力。
///
/// 一个模块可以声明多个图标（`statusItemSpecs`）：key 用 `code#index` 区分。
/// 带 `imageProvider` 的图标由宿主的一个定时器统一刷新（#07 的四个圆环即动态图标）。
final class StatusItemManager {
    private var items: [String: NSStatusItem] = [:]         // key = "code#index"
    private var specs: [String: StatusItemSpec] = [:]       // 仅保存已启用的图标，动态刷新用
    private var targets: [String: StatusItemTarget] = [:]   // 强引用 action target
    private var observers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?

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
            for spec in module.statusItemSpecs {
                guard let note = spec.changeNotification else { continue }
                observers.append(center.addObserver(
                    forName: note, object: nil, queue: .main
                ) { [weak self] _ in self?.refreshAll() })
            }
        }
        refreshAll()
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        for (_, item) in items {
            NSStatusBar.system.removeStatusItem(item)
        }
        items.removeAll()
        specs.removeAll()
        targets.removeAll()
        removeObservers()
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    private func refreshAll() {
        // NSStatusBar 把新图标插到已有图标的左侧，所以先按「模块编号升序 + 图标顺序」
        // 展平，再整体倒序创建，屏幕上从左到右才会与展平顺序一致（#01 复位在最左，
        // #07 四圆环随后，工具箱主图标恒最右）。
        let all = ModuleRegistry.shared.modules(with: .statusItem).flatMap { module in
            module.statusItemSpecs.enumerated().map { (module, $0.offset, $0.element) }
        }
        for (module, index, spec) in all.reversed() {
            refresh(module: module, index: index, spec: spec)
        }
        syncRefreshTimer()
    }

    private func key(_ module: ToolboxModule, _ index: Int) -> String {
        "\(module.code)#\(index)"
    }

    private func refresh(module: ToolboxModule, index: Int, spec: StatusItemSpec) {
        let k = key(module, index)

        let enabled: Bool
        if let enabledKey = spec.enabledKey {
            if UserDefaults.standard.object(forKey: enabledKey) == nil {
                enabled = spec.enabledDefault
            } else {
                enabled = UserDefaults.standard.bool(forKey: enabledKey)
            }
        } else {
            enabled = true
        }

        if enabled {
            specs[k] = spec
            if items[k] == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = spec.autosaveName ?? "com.example.mactoolbox.statusitem.\(k)"
                configure(item, with: spec, module: module, key: k)
                items[k] = item
            }
        } else {
            specs.removeValue(forKey: k)
            if let item = items.removeValue(forKey: k) {
                NSStatusBar.system.removeStatusItem(item)
                targets.removeValue(forKey: k)
            }
        }
    }

    private func configure(_ item: NSStatusItem, with spec: StatusItemSpec,
                           module: ToolboxModule, key: String) {
        // 动态图标先画一帧，避免等到第一次定时器触发前出现空白。
        if let provider = spec.imageProvider, let image = provider(item.button?.effectiveAppearance) {
            item.button?.image = image
        } else if let image = NSImage(systemSymbolName: spec.symbolName, accessibilityDescription: module.name)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)) {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = module.name
        }
        item.button?.toolTip = spec.toolTip.isEmpty ? nil : spec.toolTip
        if let label = spec.accessibilityLabel {
            item.button?.setAccessibilityLabel(label)
        }

        let target = StatusItemTarget(spec: spec)
        targets[key] = target
        item.button?.sendAction(on: [.leftMouseUp])
        item.button?.target = target
        item.button?.action = #selector(StatusItemTarget.performClick)

        // 透明覆盖层区分左右键：左键仍执行图标功能，右键弹出该模块的设置浮窗。
        // 不修改 StatusItemSpec 契约——宿主按「有 settings 能力」统一处理。
        if let button = item.button, module.capabilities.contains(.settings) {
            let view = StatusItemClickView(frame: button.bounds)
            view.autoresizingMask = [.width, .height]
            view.onLeftClick = {
                if let onAnchorClick = spec.onAnchorClick {
                    onAnchorClick(button)
                } else {
                    spec.onClick?()
                }
            }
            view.onRightClick = {
                if let onRightClick = spec.onRightClick {
                    onRightClick()
                } else {
                    NotificationCenter.default.post(name: .toolboxQuickSettingsRequest,
                                                    object: module.code)
                }
            }
            button.addSubview(view)
        }
    }

    // MARK: - 动态图标刷新

    /// 所有已启用、带 imageProvider 的图标共用一个定时器，间隔取最小值。
    private func syncRefreshTimer() {
        let intervals = specs.values.compactMap { $0.imageProvider != nil ? $0.refreshInterval : nil }
        guard let interval = intervals.min() else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            return
        }
        if let timer = refreshTimer, abs(timer.timeInterval - interval) < 0.001 { return }
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickDynamic()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func tickDynamic() {
        for (k, spec) in specs {
            guard let provider = spec.imageProvider,
                  let item = items[k],
                  let image = provider(item.button?.effectiveAppearance) else { continue }
            if item.button?.image === image { continue }
            item.button?.image = image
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
    @objc func performClick() { spec.onClick?() }
}
