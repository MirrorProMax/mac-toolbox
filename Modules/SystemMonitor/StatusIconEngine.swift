import AppKit

/// #07 四个圆环的图标引擎：四个图标收回主 App，共用一份 `SystemMetrics`。
///
/// 低频采样（5 秒一次）只用来发现「数值是否变化」；真正重绘只在变化后的
/// 0.5 秒短动画（10fps × 5 帧）里发生，静止时零位图重绘。动画期间不再采样，
/// 呈现值由 `SystemMetrics.displaySnapshot()` 缓动，目标恒定、不会抽搐。
final class StatusIconEngine {
    static let shared = StatusIconEngine()

    private let metrics = SystemMetrics.shared
    private let sampleInterval: TimeInterval = 5.0
    private var sampleTimer: Timer?
    private var animationTimer: Timer?
    private var animationFrames = 0

    /// 每个圆环最近一次画出的图像与快照，供宿主按需取用 / 跳过无变化重绘。
    private var images: [IndicatorKind: NSImage] = [:]
    private var lastDrawn: [IndicatorKind: SystemMetrics.Snapshot] = [:]
    /// 宿主按钮的 effectiveAppearance（浅色菜单栏可能因深色壁纸自动变暗）。
    private var appearanceOf: [IndicatorKind: NSAppearance] = [:]
    private var ranking: [IndicatorKind: RankingPopoverController] = [:]

    private init() {}

    func start() {
        guard sampleTimer == nil else { return }
        let timer = Timer(timeInterval: sampleInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        sampleTimer = timer
    }

    func stop() {
        sampleTimer?.invalidate()
        sampleTimer = nil
        animationTimer?.invalidate()
        animationTimer = nil
        RankingPopoverController.closeActive()
        ranking.removeAll()
        images.removeAll()
        lastDrawn.removeAll()
        appearanceOf.removeAll()
    }

    /// 偏好键字面值不变（持久化契约），默认显示。
    func isEnabled(_ kind: IndicatorKind) -> Bool {
        let standard = UserDefaults.standard
        return standard.object(forKey: kind.preferenceKey) != nil
            ? standard.bool(forKey: kind.preferenceKey) : true
    }

    /// 宿主 StatusItemManager 的动态图标回调。
    func image(for kind: IndicatorKind, appearance: NSAppearance?) -> NSImage? {
        guard isEnabled(kind) else { return nil }
        if let appearance {
            if let previous = appearanceOf[kind], previous.isEqual(appearance) {
                // 外观未变，直接返回缓存图像，零重绘。
            } else {
                appearanceOf[kind] = appearance
                if let snapshot = lastDrawn[kind] {
                    return draw(snapshot, kind: kind, appearance: appearance)
                }
            }
        }
        if let cached = images[kind] { return cached }
        return draw(metrics.snapshot(), kind: kind, appearance: appearance)
    }

    /// 左键：相对该圆环按钮弹出排行 popover，互斥关闭其它圆环的 popover。
    func toggleRanking(kind: IndicatorKind, anchor: NSView) {
        let controller: RankingPopoverController
        if let existing = ranking[kind] {
            controller = existing
        } else {
            controller = RankingPopoverController(kind: kind)
            ranking[kind] = controller
        }
        controller.toggle(relativeTo: anchor)
    }

    private func tick() {
        let enabled = IndicatorKind.allCases.filter(isEnabled)
        guard !enabled.isEmpty else {
            animationTimer?.invalidate()
            animationTimer = nil
            return
        }
        guard animationTimer == nil else { return }
        let actual = metrics.snapshot()
        let changedKinds = enabled.filter { kind in
            guard let last = lastDrawn[kind] else { return true }
            return Self.changed(actual, last, kind: kind)
        }
        guard !changedKinds.isEmpty else { return }

        // 目标锁定：必须先画起点、再逐帧过渡；先画目标再插值回起点会抽搐。
        let start = metrics.beginDisplayAnimation()
        animationFrames = 0
        for kind in changedKinds {
            draw(start, kind: kind, appearance: appearanceOf[kind])
        }
        notifyChanged()
        let timer = Timer(timeInterval: 1.0 / 10, repeats: true) { [weak self] _ in
            self?.animateTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    /// 推送式刷新：由引擎在图像真的变了的那一帧通知宿主，宿主不再 0.1s 定时问一遍。
    private func notifyChanged() {
        NotificationCenter.default.post(name: .systemMonitorIconsDidChange, object: nil)
    }

    private func animateTick() {
        animationFrames += 1
        let current = metrics.displaySnapshot()
        var drew = false
        for kind in IndicatorKind.allCases.filter(isEnabled) {
            guard let last = lastDrawn[kind] else {
                draw(current, kind: kind, appearance: appearanceOf[kind])
                drew = true
                continue
            }
            if Self.changed(current, last, kind: kind) {
                draw(current, kind: kind, appearance: appearanceOf[kind])
                drew = true
            }
        }
        if drew { notifyChanged() }
        if animationFrames >= SystemMetrics.displayFrames {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    /// 各指标只看自己那一列；阈值按显示精度取，避免 0.1% 的抖动反复触发动画。
    private static func changed(_ a: SystemMetrics.Snapshot, _ b: SystemMetrics.Snapshot,
                                kind: IndicatorKind) -> Bool {
        switch kind {
        case .cpu: return abs(a.cpu - b.cpu) > 0.02
        case .gpu: return abs(a.gpu - b.gpu) > 0.02
        case .ram: return abs(a.memoryUsed - b.memoryUsed) > 0.008
                    || a.memoryPressure != b.memoryPressure
        // 双环：平均温（上层彩色）与最高温（底层中性色）任一变化超 0.4℃ 都要重绘。
        case .temp: return abs(a.tempPressure - b.tempPressure) > 0.004
                    || abs(a.tempMax - b.tempMax) > 0.4
        }
    }

    @discardableResult
    private func draw(_ s: SystemMetrics.Snapshot, kind: IndicatorKind,
                      appearance: NSAppearance?) -> NSImage {
        let foreground = RingIcon.foreground(for: appearance)
        let image: NSImage
        switch kind {
        case .cpu:
            image = RingIcon.make(label: kind.label, fraction: s.cpu, tail: 0,
                                  color: RingIcon.color(for: s.cpu, warn: 0.6, critical: 0.85),
                                  foreground: foreground)
        case .gpu:
            image = RingIcon.make(label: kind.label, fraction: s.gpu, tail: 0,
                                  color: RingIcon.color(for: s.gpu, warn: 0.7, critical: 0.9),
                                  foreground: foreground)
        case .ram:
            image = RingIcon.make(label: kind.label, fraction: s.memoryUsed,
                                  tail: max(0, s.memoryTotal - s.memoryUsed),
                                  color: RingIcon.color(forPressure: s.memoryPressure),
                                  foreground: foreground)
        case .temp:
            // 双环：上层彩色 = 平均温度压力率，底层中性色 = 最高温 / 100。
            image = RingIcon.makeTemperatureWithPeak(
                label: kind.label, pressure: s.tempPressure, peak: s.tempMax / 100,
                color: RingIcon.color(forTemperature: s.tempPressure * 100),
                foreground: foreground)
        }
        images[kind] = image
        lastDrawn[kind] = s
        return image
    }
}

extension Notification.Name {
    /// 四个圆环中任一图像已更新（采样变化 / 动画帧），宿主收到后重取图像。
    static let systemMonitorIconsDidChange = Notification.Name("systemMonitorIconsDidChange")
}
