import AppKit
import SwiftUI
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
final class DropCollectorPanel {
    private let panel: NSPanel
    private let state: DropCollectorState
    private weak var anchor: NSStatusBarButton?
    private var onChoose: ((FileFeature, [URL]) -> Void)?
    private var onDismiss: (() -> Void)?

    init(state: DropCollectorState,
         onChoose: @escaping (FileFeature, [URL]) -> Void,
         onDismiss: @escaping () -> Void) {
        self.state = state
        self.onChoose = onChoose
        self.onDismiss = onDismiss

        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 260),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false

        let root = DropCollectorView(state: state, onChoose: { [weak self] feature in
            guard let self else { return }
            let urls = self.state.files
            if !urls.isEmpty { self.onChoose?(feature, urls) }
        }, onCancel: { [weak self] in
            self?.hide()
            self?.onDismiss?()
        })
        panel.contentViewController = NSHostingController(rootView: root)
    }

    /// 把面板定位到菜单栏按钮正下方。
    func show(anchor: NSStatusBarButton?) {
        self.anchor = anchor
        guard let anchor, let window = anchor.window else {
            panel.center()
            panel.orderFrontRegardless()
            return
        }
        // frame 在父视图坐标系，先转成窗口坐标再转屏幕坐标。
        let buttonRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let panelSize = panel.frame.size
        let x = min(max(buttonRect.minX - 40, 8),
                    NSScreen.main?.visibleFrame.maxX ?? buttonRect.minX - panelSize.width + 8)
        let y = buttonRect.minY - panelSize.height - 6
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
        state.isTargeted = false
    }

    var isVisible: Bool { panel.isVisible }
}

private struct DropCollectorView: View {
    @ObservedObject var state: DropCollectorState
    let onChoose: (FileFeature) -> Void
    let onCancel: () -> Void

    private var available: [FileFeature] {
        FileFeatureRegistry.shared.available(for: state.files)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "tray.and.arrow.down").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("文件收集容器").font(.headline)
                    Text("松开鼠标放进文件，可继续拖入多个").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { onCancel() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("关闭并清空")
            }

            if state.files.isEmpty {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                    .foregroundStyle(state.isTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
                    .frame(height: 70)
                    .overlay(
                        Text(state.isTargeted ? "松手即可放入" : "把文件拖到这里")
                            .font(.callout).foregroundStyle(.secondary)
                    )
                    .onDrop(of: [.fileURL], isTargeted: $state.isTargeted) { providers in
                        loadURLs(providers) { urls in state.add(urls) }
                        return true
                    }
            } else {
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
                        Label("选择要使用的功能（\(available.count)）", systemImage: "square.stack.3d.up")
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
                    Text("这些文件暂无可用功能").font(.caption).foregroundStyle(.orange)
                }

                Button("清空") { state.clear() }.font(.caption)
            }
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
            Text("要用哪个功能处理这些文件？")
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
