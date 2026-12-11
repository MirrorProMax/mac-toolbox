import AppKit
import SwiftUI

/// #07 状态图标左键排行榜窗口。只由 helper 进程持有，不进主 App 设置体系。
struct RankingView: View {
    @ObservedObject var model: ProcessRanking

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if model.kind == .gpu {
                gpuTrend
            } else {
                list
            }
            Spacer(minLength: 0)
            Text(hint).font(.caption).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(width: 420, height: 520, alignment: .topLeading)
    }

    private var title: String {
        switch model.kind {
        case .cpu: return "CPU 占用排行"
        case .gpu: return "GPU 占用趋势"
        case .ram: return "内存占用排行"
        case .temp: return "能耗影响排行"
        }
    }

    private var hint: String {
        switch model.kind {
        case .cpu: return "最近 5 秒 · 按 App 聚合"
        case .gpu: return "最近 2.5 分钟 · 整机利用率"
        case .ram: return "当前物理内存 · 按 App 聚合"
        case .temp: return "自启动起最多 12 小时 · 相对值 0–100"
        }
    }

    private var list: some View {
        VStack(spacing: 6) {
            ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                HStack(spacing: 8) {
                    Text("\(index + 1)").frame(width: 18, alignment: .trailing)
                        .foregroundColor(.secondary).monospacedDigit()
                    Text(entry.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(entry.value).monospacedDigit()
                }
            }
            if model.entries.isEmpty {
                Text("正在采样…").foregroundColor(.secondary)
            }
        }
    }

    private var gpuTrend: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "%.0f%%", model.gpuCurrent * 100))
                .font(.system(size: 40, weight: .semibold)).monospacedDigit()
            GeometryReader { geo in
                let samples = model.gpuHistory
                if samples.count > 1 {
                    let peak = max(samples.max() ?? 0.01, 0.01)
                    Path { path in
                        for (index, value) in samples.enumerated() {
                            let x = CGFloat(index) / CGFloat(samples.count - 1) * geo.size.width
                            let y = geo.size.height - CGFloat(min(1, value / peak)) * geo.size.height
                            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(Color.accentColor, lineWidth: 2)
                }
            }
            .frame(height: 220)
        }
    }
}

/// 左键点圆环弹出的排行详情：用 NSPopover（无标题栏 / 关闭按钮，点外部自动关闭）。
/// popover 关闭即停止采样，不让 helper 常驻无谓地读进程。
final class RankingPopoverController: NSObject, NSPopoverDelegate {
    private let model: ProcessRanking
    private let kind: IndicatorKind
    private let popover = NSPopover()
    private var started = false
    private var closeObserver: NSObjectProtocol?
    /// 菜单栏 App 是 accessory（无主窗口、永不激活），`.transient` 的「点外部关闭」
    /// 依赖常规 App 的激活状态切换，在 accessory 上不可靠——点其他 App / 桌面不会关。
    /// 用全局鼠标监听补上：监听到本 App 之外的点击就主动关（popover 自身点击不走 global monitor）。
    private var outsideClickMonitor: Any?

    init(kind: IndicatorKind) {
        self.kind = kind
        self.model = ProcessRanking(kind: kind)
        super.init()
        popover.contentViewController = NSHostingController(
            rootView: RankingView(model: model))
        popover.contentSize = NSSize(width: 420, height: 520)
        popover.behavior = .transient   // 点 popover 外部任意处自动关闭
        popover.delegate = self

        // 跨进程互斥：别的 helper 弹出前会广播关闭通知，收到就关掉自己。
        // object 是发起方 kind.rawValue，用来过滤自己（避免自己关自己）。
        // 主线程队列：popover.close() 必须在主线程调用。
        closeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(StatusBridge.closeRankingNotification),
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.started else { return }
            guard let source = note.object as? String, source != self.kind.rawValue else { return }
            self.popover.close()
        }
    }

    deinit {
        if let closeObserver {
            DistributedNotificationCenter.default().removeObserver(closeObserver)
        }
        removeOutsideClickMonitor()
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        // global monitor 只收到「发生在别的 App / 桌面」的点击；
        // 点自己的 popover 与菜单栏按钮走 local 分发，不会触发它，不会误关自己。
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.started else { return }
            // 关闭与停采样必须回主线程（popover 操作线程安全）。
            DispatchQueue.main.async { self.popover.close() }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    /// 相对菜单栏按钮弹出（箭头指向按钮）。重复点同一个图标则关闭，避免叠加。
    func toggle(relativeTo anchor: NSView) {
        if started {
            popover.close()
            return
        }
        // 先让其他三个 helper 关掉各自的 popover（含停止采样），再弹自己的。
        // 自己刚要弹，广播里带自己的 kind，监听端会过滤掉，不会误关。
        DistributedNotificationCenter.default().post(
            name: Notification.Name(StatusBridge.closeRankingNotification),
            object: kind.rawValue)
        model.start()
        started = true
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        installOutsideClickMonitor()
    }

    // MARK: NSPopoverDelegate
    func popoverDidClose(_ notification: Notification) {
        removeOutsideClickMonitor()
        model.stop()
        started = false
    }
}
