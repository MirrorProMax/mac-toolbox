import AppKit
import ServiceManagement
import UniformTypeIdentifiers

/// 偏好设置窗口与 AppDelegate 之间的回调契约。
/// 窗口只改 Settings / 调用这些动作,是否真正影响事件监听(启动/停止 tap)由主程序裁决。
protocol PreferencesCoordinator: AnyObject {
    /// 启用开关 / 长按时长 / 排除列表 任一变更后,重新评估 tap 是否应运行。
    func reevaluateTapState()
    /// 设置登录自启(throw 表示 SMAppService 注册/注销失败)。
    func setLaunchAtLogin(_ enabled: Bool) throws
    /// 由 Bundle ID 反查可读 App 名称。
    func displayName(for bundleID: String) -> String
}

/// 偏好设置窗口内容视图:把原本散落在菜单栏的「启用开关 / 长按时长 / 登录自启 / 排除列表」
/// 全部集中到一个窗口里管理。排除列表(白名单反面)即"前台时暂停保护"的 App。
final class PreferencesViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    private let settings: Settings
    private weak var coordinator: PreferencesCoordinator?

    // 通用
    private let enabledButton = NSButton(checkboxWithTitle: "启用 Cmd+Q 防误触", target: nil, action: nil)
    private let durationSlider: NSSlider = {
        let s = NSSlider()
        s.doubleValue = 0.5
        s.minValue = 0.1
        s.maxValue = 1.0
        return s
    }()
    private let durationLabelField = NSTextField(labelWithString: "")
    private let loginButton = NSButton(checkboxWithTitle: "登录时自动启动", target: nil, action: nil)

    // 排除列表
    private let tableView = NSTableView()
    /// 标准 +/− 控件:分段控件,第 0 段「+」带下拉菜单(加入当前 App / 加入其他 App…),第 1 段「−」移除所选。
    private let addRemoveControl: NSSegmentedControl = {
        let c = NSSegmentedControl()
        c.segmentCount = 2
        c.setImage(NSImage(named: NSImage.addTemplateName), forSegment: 0)
        c.setImage(NSImage(named: NSImage.removeTemplateName), forSegment: 1)
        c.setWidth(28, forSegment: 0)
        c.setWidth(28, forSegment: 1)
        c.target = nil
        c.action = nil
        return c
    }()
    private var excluded: [String] = []

    init(settings: Settings, coordinator: PreferencesCoordinator) {
        self.settings = settings
        self.coordinator = coordinator
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true

        // 通用区控件
        durationSlider.numberOfTickMarks = Settings.allowedDurations.count
        durationSlider.tickMarkPosition = .below
        durationSlider.allowsTickMarkValuesOnly = true
        durationSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        durationSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        enabledButton.target = self
        enabledButton.action = #selector(enabledChanged)
        durationSlider.target = self
        durationSlider.action = #selector(durationChanged)
        loginButton.target = self
        loginButton.action = #selector(loginChanged)
        addRemoveControl.target = self
        addRemoveControl.action = #selector(addRemoveClicked)
        let addMenu = NSMenu()
        addMenu.addItem(withTitle: "加入当前 App", action: #selector(addCurrent), keyEquivalent: "")
        addMenu.addItem(withTitle: "加入其他 App…", action: #selector(addOther), keyEquivalent: "")
        addMenu.items.forEach { $0.target = self }
        addRemoveControl.setMenu(addMenu, forSegment: 0)

        // 排除列表表格
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        column.title = "不保护的 App（前台时暂停保护）"
        column.width = 400
        tableView.addTableColumn(column)
        tableView.headerView = NSTableHeaderView()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.rowHeight = 30
        tableView.allowsEmptySelection = true

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 170).isActive = true

        // 根布局
        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 18
        root.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        root.alignment = .leading

        let sliderRow = row([durationSlider])
        sliderRow.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let genSection = section(title: "通用", views: [
            row([enabledButton]),
            row([label("长按时长"), durationLabelField]),
            sliderRow,
            row([loginButton]),
        ])

        let exclHint = NSTextField(wrappingLabelWithString: "不保护的 App：列表内的 App 处于前台时，本工具暂停 Cmd+Q 防误触。")
        exclHint.font = NSFont.systemFont(ofSize: 11)
        exclHint.textColor = .secondaryLabelColor
        exclHint.preferredMaxLayoutWidth = 420

        let btnRow = NSStackView(views: [addRemoveControl])
        btnRow.spacing = 8

        let exclSection = section(title: "不保护的 App（排除列表）", views: [exclHint, scroll, btnRow])

        root.addArrangedSubview(genSection)
        root.addArrangedSubview(exclSection)

        let versionField = NSTextField(labelWithString: "版本 v\(appVersionString())")
        versionField.font = NSFont.systemFont(ofSize: 10)
        versionField.textColor = .tertiaryLabelColor
        versionField.alignment = .center
        root.addArrangedSubview(versionField)

        view.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            root.topAnchor.constraint(equalTo: view.topAnchor),
            root.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor),
        ])
    }

    // MARK: - 布局辅助

    private func section(title: String, views: [NSView]) -> NSView {
        let header = NSTextField(labelWithString: title)
        header.font = NSFont.boldSystemFont(ofSize: 13)
        let stack = NSStackView(views: [header] + views)
        stack.orientation = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return stack
    }

    private func row(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.alignment = .centerY
        return stack
    }

    private func label(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.preferredMaxLayoutWidth = 240
        return f
    }

    // MARK: - 生命周期

    override func viewWillAppear() {
        super.viewWillAppear()
        let d = settings.holdDuration
        enabledButton.state = settings.enabled ? .on : .off
        durationSlider.doubleValue = d
        updateDurationLabel(d)
        loginButton.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        excluded = settings.excludedApps
        tableView.reloadData()
    }

    // MARK: - 动作

    @objc private func enabledChanged() {
        settings.enabled = enabledButton.state == .on
        coordinator?.reevaluateTapState()
    }

    @objc private func durationChanged() {
        let v = round(durationSlider.doubleValue * 20) / 20
        settings.holdDuration = v
        durationSlider.doubleValue = v
        updateDurationLabel(v)
    }

    @objc private func loginChanged() {
        let want = loginButton.state == .on
        do {
            try coordinator?.setLaunchAtLogin(want)
        } catch {
            // 失败回滚勾选态
            loginButton.state = want ? .off : .on
            NSLog("[MacExitLock] 登录自启设置失败: \(error.localizedDescription)")
        }
    }

    @objc private func addCurrent() {
        guard let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              bid != Bundle.main.bundleIdentifier else { return }
        addExclusion(bid)
    }

    @objc private func addOther() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择要加入排除列表的 App"
        if panel.runModal() == .OK,
           let url = panel.url,
           let bid = Bundle(url: url)?.bundleIdentifier {
            addExclusion(bid)
        }
    }

    @objc private func removeSelected() {
        let rowIdx = tableView.selectedRow
        guard rowIdx >= 0, rowIdx < excluded.count else { return }
        let bid = excluded[rowIdx]
        var list = settings.excludedApps
        list.removeAll { $0 == bid }
        settings.excludedApps = list
        excluded = settings.excludedApps
        tableView.reloadData()
        coordinator?.reevaluateTapState()
    }

    /// 标准 +/− 控件点击回调:
    /// - 第 0 段「+」:已通过 setMenu 绑定下拉菜单(加入当前 App / 加入其他 App…),系统自动弹出,无需手动处理;
    /// - 第 1 段「−」:移除表格中所选的 App。
    @objc private func addRemoveClicked() {
        if addRemoveControl.selectedSegment == 1 {
            removeSelected()
        }
    }

    private func addExclusion(_ bid: String) {
        guard !excluded.contains(bid) else { return }
        var list = settings.excludedApps
        list.append(bid)
        settings.excludedApps = list
        excluded = settings.excludedApps
        tableView.reloadData()
        coordinator?.reevaluateTapState()
    }

    private func updateDurationLabel(_ v: Double) {
        let cents = Int(round(v * 100))
        if cents % 100 == 0 {
            durationLabelField.stringValue = "\(cents / 100) 秒"
        } else if cents % 10 == 0 {
            durationLabelField.stringValue = "\(Double(cents) / 100) 秒"
        } else {
            durationLabelField.stringValue = String(format: "%.2f 秒", v)
        }
    }

    private func appPath(for bid: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?.path
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { excluded.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let bid = excluded[row]
        let name = coordinator?.displayName(for: bid) ?? bid
        let cell = NSTableCellView()
        cell.wantsLayer = true

        let path = appPath(for: bid)
        let icon = path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage()
        let iv = NSImageView(image: icon)
        iv.imageScaling = .scaleProportionallyDown
        iv.frame = NSRect(x: 4, y: 6, width: 20, height: 20)

        let tf = NSTextField(labelWithString: "\(name)  ·  \(bid)")
        tf.font = NSFont.systemFont(ofSize: 12)
        tf.lineBreakMode = .byTruncatingTail
        tf.drawsBackground = false
        tf.isBezeled = false
        tf.frame = NSRect(x: 32, y: 8, width: max(60, tableView.bounds.width - 40), height: 18)

        cell.addSubview(iv)
        cell.addSubview(tf)
        return cell
    }
}
