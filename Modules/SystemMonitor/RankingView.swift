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
        case .temp: return "CPU 耗时排行"
        }
    }

    private var hint: String {
        switch model.kind {
        case .cpu: return "最近 1 秒 · 按 App 聚合"
        case .gpu: return "最近 30 秒 · 整机利用率"
        case .ram: return "当前物理内存 · 按 App 聚合"
        case .temp: return "自启动起最多 12 小时 · CPU 时间相对值 0–100"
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

/// 包装成 NSWindowController，窗口关闭即停止采样，不让 helper 常驻无谓地读进程。
final class RankingWindowController: NSWindowController {
    private let model: ProcessRanking
    private var started = false

    init(kind: IndicatorKind) {
        let model = ProcessRanking(kind: kind)
        self.model = model
        let window = NSWindow(contentViewController: NSHostingController(rootView: RankingView(model: model)))
        window.styleMask = [.titled, .closable]
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.title = "\(kind.label) 排行"
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        if !started {
            model.start()
            started = true
        }
        guard let window else { return }
        let size = NSSize(width: 420, height: 520)
        window.setContentSize(size)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(mouse.x - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(mouse.y - size.height - 12, visible.minY + 8), visible.maxY - size.height - 8)
        window.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension RankingWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        model.stop()
        started = false
    }
}
