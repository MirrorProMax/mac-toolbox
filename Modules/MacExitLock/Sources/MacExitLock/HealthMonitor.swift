import Foundation
import CoreGraphics

/// 看门狗:周期校验事件 tap 是否仍启用,连续异常则重启,防止 tap 被系统静默停用后防护失效。
/// 借鉴自 dudukee/SlowQuit 的 HealthMonitor —— 即使 handle() 能恢复 .tapDisabledByXxx 事件,
/// 仍可能存在 tap 被停用却未发事件通知的静默场景,主动巡检更稳健。
///
/// 会话感知(本版新增):会话切出(快速用户切换)期间必须跳过巡检,绝不 restart() —— 
/// 否则会把已经失效的跨会话 tap 反复复活,放大「按键被吞 + 进度条不弹」的黑洞问题。
final class HealthMonitor {
    private weak var eventMonitor: EventMonitor?
    private var timer: Timer?
    private let checkInterval: TimeInterval = 30.0   // 巡检间隔(秒)
    private let maxConsecutiveFailures = 2           // 连续失败达此值才重启,避免误报
    private var consecutiveFailures = 0

    /// 会话是否活动的外部判定(由 AppDelegate 注入)。
    /// 返回 false 时跳过本次巡检,清空失败计数,绝不触发 restart()。
    var isSessionActive: () -> Bool = { true }

    init(eventMonitor: EventMonitor) {
        self.eventMonitor = eventMonitor
    }

    /// 启动看门狗(主运行循环 common mode,带 10% 容差以降低功耗)。
    func start() {
        guard timer == nil else { return }
        let t = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            self?.check()
        }
        t.tolerance = checkInterval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DiagnosticLog.log("看门狗已启动(间隔 \(Int(checkInterval))s)")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        consecutiveFailures = 0
        DiagnosticLog.log("看门狗已停止")
    }

    private func check() {
        // 会话非活动:跳过巡检,绝不重启(避免复活跨会话的失效 tap)。
        guard isSessionActive() else {
            consecutiveFailures = 0
            DiagnosticLog.log("看门狗:会话非活动,跳过巡检")
            return
        }
        guard let monitor = eventMonitor else { return }
        // 总开关关闭或排除列表暂停时 tap 本就未运行,不视为异常
        guard monitor.isRunning else {
            consecutiveFailures = 0
            return
        }
        if monitor.isEventTapEnabled() {
            consecutiveFailures = 0
            DiagnosticLog.log("看门狗:巡检正常(tap enabled=true)")
        } else {
            consecutiveFailures += 1
            DiagnosticLog.log("⚠️ 看门狗:事件 tap 异常(连续 \(consecutiveFailures) 次)")
            if consecutiveFailures >= maxConsecutiveFailures {
                DiagnosticLog.log("看门狗:连续异常,尝试彻底重建事件 tap")
                monitor.restart()
                consecutiveFailures = 0
            }
        }
    }
}
