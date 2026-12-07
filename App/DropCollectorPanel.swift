import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// 拖放收集状态：在菜单栏图标附近展开的小容器里累计用户拖入的文件。
final class DropCollectorState: ObservableObject {
    @Published var files: [URL] = []
    @Published var isTargeted = false
    @Published var showFeaturePicker = false

    func add(_ urls: [URL]) {
        var seen = Set(files.map(\.absoluteString))
        for url in urls where !seen.contains(url.absoluteString) {
            seen.insert(url.absoluteString)
            files.append(url)
        }
    }

    func clear() {
        files.removeAll()
    }
}

/// 附着在菜单栏图标下方的浮动面板：拖动时展开，收集文件并提供功能选择。
/// 空状态是一个小正方形接收区（1.5 倍菜单栏图标边长，可拖动）；收到文件后展开成列表。
final class DropCollectorPanel {
    /// 空状态正方形的边长倍数：菜单栏图标边长 × 1.5。
    private static let compactIconScale: CGFloat = 1.5
    /// 有文件时展开面板的固定宽度。
    private static let expandedWidth: CGFloat = 340

    private let panel: NSPanel
    private let state: DropCollectorState
    private weak var anchor: NSStatusBarButton?
    private var onChoose: ((FileFeature, [URL]) -> Void)?
    private var onDismiss: (() -> Void)?
    private var sizeCancellable: AnyCancellable?
    private var hoverHideCancellable: AnyCancellable?
    private var hoverHideWorkItem: DispatchWorkItem?
    /// 悬停超时自动收起后的看护轮询：光标离开投放区原位置时重新展开。
    private var reappearPollTimer: Timer?

    init(state: DropCollectorState,
         onChoose: @escaping (FileFeature, [URL]) -> Void,
         onDismiss: @escaping () -> Void) {
        self.state = state
        self.onChoose = onChoose
        self.onDismiss = onDismiss

        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true

        let root = DropCollectorView(state: state, onChoose: { [weak self] feature in
            guard let self else { return }
            let urls = self.state.files
            if !urls.isEmpty { self.onChoose?(feature, urls) }
        }, onCancel: { [weak self] in
            self?.hide()
            self?.onDismiss?()
        })
        // 不用 NSHostingController：它内部的 NSHostingView 默认把鼠标事件吃掉，
        // `isMovableByWindowBackground` 不会生效，面板就拖不动了。换成声明了
        // `mouseDownCanMoveWindow = true` 的宿主视图，非交互区域按住即可拖动窗口。
        panel.contentView = MovableHostingView(rootView: root)

        // 文件增删时在紧凑正方形 / 展开列表之间切换尺寸。
        sizeCancellable = state.$files
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateSize() }

        // 文件悬停在投放区上超过设定时长后自动关闭（0 = 禁用）。
        // removeDuplicates 避免拖放过程中 isTargeted 重渲染导致的重复调度。
        hoverHideCancellable = state.$isTargeted
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] targeted in
                guard let self else { return }
                self.hoverHideWorkItem?.cancel()
                self.hoverHideWorkItem = nil
                guard targeted else { return }
                let intervalMs = Preferences.dropZoneHoverHideMs
                guard intervalMs > 0 else { return }
                let item = DispatchWorkItem { [weak self] in
                    guard let self, self.state.isTargeted else { return }
                    // 自动收起不清文件（可能已收集）：只隐藏面板，随后进入看护轮询。
                    self.hide()
                    self.startReappearWatch()
                }
                self.hoverHideWorkItem = item
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + Double(intervalMs) / 1000.0, execute: item)
            }
    }

    /// 按内容状态调整面板尺寸：空 = 1.5 倍图标边长的正方形；有文件 = 展开列表。
    private func updateSize() {
        let size: NSSize
        if state.files.isEmpty {
            let iconSide = anchor?.bounds.height ?? 24
            let side = ceil(iconSide * Self.compactIconScale)
            size = NSSize(width: side, height: side)
        } else {
            size = NSSize(width: Self.expandedWidth, height: 260)
        }
        panel.setContentSize(size)
    }

    /// 把面板定位到菜单栏按钮正下方。已可见时不重新定位——用户可能刚把它拖到别处。
    func show(anchor: NSStatusBarButton?) {
        reappearPollTimer?.invalidate()
        reappearPollTimer = nil
        self.anchor = anchor
        updateSize()
        if panel.isVisible {
            panel.orderFrontRegardless()
            return
        }
        guard let anchor, let window = anchor.window else {
            panel.center()
            panel.orderFrontRegardless()
            return
        }
        // frame 在父视图坐标系，先转成窗口坐标再转屏幕坐标。
        let buttonRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let panelSize = panel.frame.size
        let x = min(max(buttonRect.midX - panelSize.width / 2, 8),
                    NSScreen.main?.visibleFrame.maxX ?? buttonRect.minX - panelSize.width + 8)
        let y = buttonRect.minY - panelSize.height - 6
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.orderFrontRegardless()
    }

    func hide() {
        reappearPollTimer?.invalidate()
        reappearPollTimer = nil
        panel.orderOut(nil)
        state.isTargeted = false
    }

    /// 悬停超时自动收起后的看护轮询（面板此时已 orderOut，SwiftUI 的
    /// draggingExited 不会再触发，只能靠主动探测）。0.2s 一次：
    /// - 拖拽会话结束（文件落到别处 / 取消）→ 保持收起，停止看护；
    /// - 光标（即被拖的文件）离开投放区原位置 → 重新展开，让位结束。
    private func startReappearWatch() {
        reappearPollTimer?.invalidate()
        let frame = panel.frame
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.reappearWatchTick(rememberedFrame: frame)
        }
        RunLoop.main.add(timer, forMode: .common)
        reappearPollTimer = timer
    }

    private func reappearWatchTick(rememberedFrame: NSRect) {
        // 拖拽会话已结束（左键松开）：文件已被投走或拖拽取消，不再打扰。
        // 实测（2026-12-07）：drag 剪贴板 changeCount 会话结束后不归零，
        // 不能用它判断会话存活，改用左键硬件状态（与 DragSessionWatcher 同判据）。
        guard (NSEvent.pressedMouseButtons & 1) != 0 else {
            reappearPollTimer?.invalidate()
            reappearPollTimer = nil
            return
        }
        // 面板若已被别处（如菜单项）重新展开，看护使命完成。
        if panel.isVisible {
            reappearPollTimer?.invalidate()
            reappearPollTimer = nil
            return
        }
        // 拖拽期间光标位置即被拖文件的位置；离开投放区原位置则重新展开。
        if !rememberedFrame.contains(NSEvent.mouseLocation) {
            reappearPollTimer?.invalidate()
            reappearPollTimer = nil
            show(anchor: anchor)
        }
    }
}

/// 菜单 / 模块触发展开拖放接收区域的统一入口。宿主（MenuBarController）启动时
/// 注册 `show` 闭包；全部源码编译为单一 target，模块层与宿主菜单都可调用。
final class DropZoneOpener {
    static let shared = DropZoneOpener()
    private init() {}
    /// 展开接收区域（默认定位到工具箱图标下方）。宿主未注册时为空操作。
    var show: (() -> Void)?
}

/// 声明「按住即拖动窗口」的宿主视图：覆盖 `mouseDownCanMoveWindow`，
/// 让 SwiftUI 内容里的非交互区域（背景 / 虚线框）成为拖动手柄；按钮等交互控件不受影响。
private final class MovableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

private struct DropCollectorView: View {
    @ObservedObject var state: DropCollectorState
    let onChoose: (FileFeature) -> Void
    let onCancel: () -> Void

    private var available: [FileFeature] {
        FileFeatureRegistry.shared.available(for: state.files)
    }

    var body: some View {
        if state.files.isEmpty {
            compactDropZone
        } else {
            expandedList
        }
    }

    /// 空状态：小正方形接收区，仅一个托盘图标。宽高由面板尺寸决定（1.5 倍图标边长）。
    private var compactDropZone: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(
                style: StrokeStyle(lineWidth: 1.5, dash: [5])))
            .foregroundStyle(state.isTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                Image(systemName: state.isTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                    .font(.system(size: 13))
                    .foregroundStyle(state.isTargeted ? Color.accentColor : .secondary)
            )
            .padding(2)
            // 左上角圆形 X：投放区出 bug 不消失时可手动关闭。
            .overlay(alignment: .topLeading) {
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                }
                .buttonStyle(.plain)
                .offset(x: 1, y: 1)
                .help("关闭投放区")
            }
            .help("把文件拖到这里")
            .onDrop(of: [.fileURL], isTargeted: $state.isTargeted) { providers in
                loadURLs(providers) { urls in state.add(urls) }
                return true
            }
    }

    /// 有文件后展开的列表 + 功能选择。
    private var expandedList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "tray.and.arrow.down").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("拖入文件").font(.headline)
                }
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("关闭并清空")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(state.files, id: \.self) { url in
                        HStack(spacing: 6) {
                            Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                            Text(url.lastPathComponent).lineLimit(1)
                            Spacer()
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 96)
            .onDrop(of: [.fileURL], isTargeted: $state.isTargeted) { providers in
                loadURLs(providers) { urls in state.add(urls) }
                return true
            }

            if !available.isEmpty {
                Button {
                    state.showFeaturePicker = true
                } label: {
                    Label("选择功能（\(available.count)）", systemImage: "square.stack.3d.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .popover(isPresented: $state.showFeaturePicker, arrowEdge: .bottom) {
                    FeaturePickerView(features: available) { feature in
                        state.showFeaturePicker = false
                        onChoose(feature)
                    }
                }
            } else {
                Text("这些文件没有可用功能").font(.caption).foregroundStyle(.orange)
            }

            Button("清空") { state.clear() }.font(.caption)
        }
        .padding(14)
        .frame(width: 340)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.25)))
        )
    }

    /// 从 NSItemProvider 读取 fileURL。
    private func loadURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        let result = NSMutableArray()
        let lock = NSLock()
        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = try? URL.fromBookmarkData(data)
                } else if let raw = item as? URL {
                    url = raw
                } else if let str = item as? String {
                    url = URL(string: str)
                }
                if let url {
                    lock.lock(); result.add(url); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            completion(result.compactMap { $0 as? URL })
        }
    }
}

/// 功能选择弹窗，单独拆出以避免 SwiftUI 在单个 body 内类型检查超时。
private struct FeaturePickerView: View {
    let features: [FileFeature]
    let onPick: (FileFeature) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("选择功能")
                .font(.headline)
                .padding(.bottom, 2)
            ForEach(features, id: \.id) { feature in
                Button {
                    onPick(feature)
                } label: {
                    HStack {
                        Image(systemName: feature.symbolName).frame(width: 20)
                        VStack(alignment: .leading) {
                            Text(feature.title)
                            Text(feature.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
            }
        }
        .padding(12)
        .frame(width: 300)
    }
}

private extension URL {
    static func fromBookmarkData(_ data: Data) throws -> URL {
        var stale = false
        return try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }
}
