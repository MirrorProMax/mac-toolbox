import AppKit

/// 工具箱主图标的交互入口（由 MenuBarController 注入），与模块子项共享同一个 NSStatusItem。
struct MenuBarMainActions {
    var onLeftClick: () -> Void
    var onRightClick: () -> Void
    var onDragEnter: () -> Void
    var onDragExit: () -> Void
    var onDrop: ([URL]) -> Void
}

/// 宿主级「菜单栏图标组」管理器。
///
/// 模块只声明 StatusItemSpec，不直接持有 NSStatusItem。整个工具箱只创建一个
/// NSStatusItem，内部由 MenuBarGroupView 按模块编号升序排布各子项、主图标恒最右。
/// 系统只看到一个图标：⌘ 拖动必然整组移动，其他 App 的图标无法插入中间。
final class StatusItemManager {
    private let item: NSStatusItem = {
        let created = NSStatusBar.system.statusItem(withLength: MenuBarGroupView.slotWidth)
        created.autosaveName = "com.example.mactoolbox.statusitem.group"
        return created
    }()
    private let groupView = MenuBarGroupView()
    private let mainActions: MenuBarMainActions
    private var specs: [String: StatusItemSpec] = [:]   // key = "code#index"，仅已启用
    private var observers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?

    init(mainActions: MenuBarMainActions) {
        self.mainActions = mainActions
        let button = item.button
        button?.image = nil
        button?.title = ""
        groupView.autoresizingMask = [.width, .height]
        groupView.frame = NSRect(x: 0, y: 0, width: MenuBarGroupView.slotWidth,
                                 height: button?.bounds.height ?? MenuBarGroupView.defaultHeight)
        button?.addSubview(groupView)
    }

    deinit { removeObservers() }

    /// 主图标锚点（弹功能菜单 / 接收面板用）。
    var anchor: NSView { groupView.mainAnchor() ?? groupView }

    func start() {
        let center = NotificationCenter.default
        // 同一模块的多个子项常共用同一个通知名（#07 四个圆环），按名字去重只注册一次，
        // 否则一次推送会触发 N 次全量 refreshAll。
        // 若该通知名下的所有 spec 都有 imageProvider（纯图像变化通知，如 #07 圆环动画帧），
        // 只走轻量 tickDynamic 换图，不重建全部槽位、不重绘静态图标。
        var declares: [(Notification.Name, Bool)] = []
        for module in ModuleRegistry.shared.modules(with: .statusItem) {
            for spec in module.statusItemSpecs {
                if let note = spec.changeNotification {
                    declares.append((note, spec.imageProvider != nil))
                }
            }
        }
        let dynamicOnly = Dictionary(declares, uniquingKeysWith: { $0 && $1 })
        for (note, isDynamicOnly) in dynamicOnly {
            observers.append(center.addObserver(
                forName: note, object: nil, queue: .main
            ) { [weak self] _ in
                if isDynamicOnly { self?.tickDynamic() } else { self?.refreshAll() }
            })
        }
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshAll() })
        refreshAll()
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        removeObservers()
        groupView.removeFromSuperview()
        NSStatusBar.system.removeStatusItem(item)
        specs.removeAll()
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        observers.removeAll()
    }

    private func key(_ module: ToolboxModule, _ index: Int) -> String {
        "\(module.code)#\(index)"
    }

    private func isEnabled(_ spec: StatusItemSpec) -> Bool {
        guard let enabledKey = spec.enabledKey else { return true }
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            return spec.enabledDefault
        }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    private func refreshAll() {
        let all = ModuleRegistry.shared.modules(with: .statusItem).flatMap { module in
            module.statusItemSpecs.enumerated().map { (module, $0.offset, $0.element) }
        }
        var slots: [MenuBarSlot] = []
        specs.removeAll()
        for (module, index, spec) in all {
            let k = key(module, index)
            guard isEnabled(spec) else { continue }
            specs[k] = spec
            let image = spec.imageProvider?(groupView.effectiveAppearance)
                ?? defaultImage(symbolName: spec.symbolName, pointSize: 15, weight: .regular)
            slots.append(MenuBarSlot(
                key: k,
                image: image,
                symbolName: spec.imageProvider == nil ? spec.symbolName : nil,
                accessibilityLabel: spec.accessibilityLabel ?? module.name,
                onLeftClick: { anchor in
                    if let onAnchorClick = spec.onAnchorClick {
                        onAnchorClick(anchor)
                    } else {
                        spec.onClick?()
                    }
                },
                onRightClick: {
                    if let onRightClick = spec.onRightClick {
                        onRightClick()
                    } else {
                        NotificationCenter.default.post(name: .toolboxQuickSettingsRequest,
                                                        object: module.code)
                    }
                }
            ))
        }
        slots.append(mainSlot())
        groupView.update(slots: slots, drag: MenuBarDragHandlers(
            onDragEnter: mainActions.onDragEnter,
            onDragExit: mainActions.onDragExit,
            onDrop: mainActions.onDrop))
        item.length = groupView.totalWidth
        syncRefreshTimer()
    }

    private func mainSlot() -> MenuBarSlot {
        let image = defaultImage(symbolName: "wrench.and.screwdriver",
                                 pointSize: 16, weight: .medium)
            ?? defaultImage(symbolName: "square.stack.3d.up", pointSize: 16, weight: .medium)
        return MenuBarSlot(
            key: "main",
            image: image,
            symbolName: "wrench.and.screwdriver",
            accessibilityLabel: "Mac 工具箱",
            onLeftClick: { [weak self] _ in self?.mainActions.onLeftClick() },
            onRightClick: { [weak self] in self?.mainActions.onRightClick() }
        )
    }

    private func defaultImage(symbolName: String, pointSize: CGFloat,
                              weight: NSFont.Weight) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    // MARK: - 动态图标刷新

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
                  let image = provider(groupView.effectiveAppearance) else { continue }
            groupView.setImage(image, for: k)
        }
    }
}

extension Notification.Name {
    /// object = 模块 code；宿主收到后弹出该模块的独立设置浮窗。
    static let toolboxQuickSettingsRequest = Notification.Name("toolboxQuickSettingsRequest")
}
