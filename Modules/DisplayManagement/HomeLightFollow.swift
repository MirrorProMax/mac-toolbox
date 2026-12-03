import Foundation
import AppKit

/// #02-2的「家庭灯亮度跟随」。
///
/// 背景：macOS 普通 AppKit App 无法直接访问 HomeKit —— HomeKit 只在 Mac Catalyst 上
/// 提供，且 `com.apple.developer.homekit` 是受限 entitlement，需要 Apple 开发者
/// 签名与描述文件；本项目是自签名菜单栏 App，不能带该 entitlement。
///
/// 因此采用系统自带的「快捷指令」作为桥：
/// 1. 用户在「快捷指令」里建一条指令，用内置动作「获取家庭状态 / Get the state of Home」
///    读取目标灯（或灯组中的一盏）的「亮度」，并把结果作为该指令的输出（0~100 的数字）；
/// 2. 本服务在「屏幕解锁 / 系统唤醒 / 开启跟随 / 手动点击」时用
///    `/usr/bin/shortcuts run <名称>` 读一次 —— 事件驱动，不周期性运行快捷指令，
///    避免菜单栏反复出现「正在运行快捷指令」提示；
/// 3. 按用户配置的区间把灯亮度线性映射到显示器亮度百分比，走 Core 的平滑 DDC 写入。
///
/// 可选的低频兜底轮询默认关闭，仅供确实需要准实时的场景；开启时菜单栏会有运行提示。
/// 只从快捷指令「读」，不回写灯，因此不会产生灯 ↔ 显示器的反馈回路。
final class HomeLightFollowService: ObservableObject {
    static let shared = HomeLightFollowService()

    /// 设置面板展示的实时状态。
    @Published private(set) var statusText = "未启用"
    @Published private(set) var lastLampBrightness: Int?
    /// 供设置面板下拉选择的快捷指令名称与外接显示器。
    @Published private(set) var shortcutNames: [String] = []
    @Published private(set) var displays: [DisplayDevice] = []
    /// 快捷指令搜索弹层的状态。放在单例里，避免状态刷新时弹层被重建关闭。
    @Published var shortcutPickerQuery = ""
    @Published var shortcutPickerPresented = false

    private let queue = DispatchQueue(label: "com.example.mactoolbox.homelight", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var observing = false
    private var observingSystemEvents = false
    private var busy = false
    private var lastAppliedPercent: Int?

    /// 屏幕解锁：系统级分布式通知，无需辅助功能权限。
    private static let screenUnlockNotification = Notification.Name("com.apple.screenIsUnlocked")

    private init() {}

    // MARK: - 生命周期

    /// 由 #02-1 的 LifecycleSpec 调用。与亮度键接管相互独立：即使按键未接管，
    /// 只要亮度模块启用，跟随仍可工作。
    func start() {
        if !observing {
            NotificationCenter.default.addObserver(
                self, selector: #selector(reconfigure), name: .toolboxHomeLightFollowDidChange, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(reconfigure), name: .toolboxBrightnessDidChange, object: nil)
            observing = true
        }
        installSystemEventsIfNeeded()
        queue.async { [weak self] in self?.reconfigureLocked() }
    }

    func stop() {
        if observing {
            NotificationCenter.default.removeObserver(self)
            observing = false
        }
        removeSystemEvents()
        queue.async { [weak self] in self?.stopLocked() }
    }

    // MARK: - 系统事件（解锁 / 唤醒）

    /// 解锁与唤醒监听常驻注册，是否响应由 `homeLightOnUnlock` 决定。
    /// 常驻而非按需注册，避免开关切换时的注册时序竞争。
    private func installSystemEventsIfNeeded() {
        guard !observingSystemEvents else { return }
        // 解锁通知来自 loginwindow 进程，必须走 DistributedNotificationCenter。
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidUnlock),
            name: Self.screenUnlockNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification, object: nil)
        observingSystemEvents = true
    }

    private func removeSystemEvents() {
        guard observingSystemEvents else { return }
        DistributedNotificationCenter.default().removeObserver(self, name: Self.screenUnlockNotification, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didWakeNotification, object: nil)
        observingSystemEvents = false
    }

    @objc private func screenDidUnlock() {
        guard Preferences.homeLightOnUnlock else { return }
        eventTriggered(reason: "解锁")
    }

    @objc private func systemDidWake() {
        guard Preferences.homeLightOnUnlock else { return }
        eventTriggered(reason: "唤醒")
    }

    /// 系统事件触发：仅在当前配置可用时读一次，不启动任何周期任务。
    private func eventTriggered(reason: String) {
        queue.async { [weak self] in
            guard let self, self.followReady else { return }
            self.publish("\(reason)触发 · 读取灯亮度…")
            self.pollLocked()
        }
    }

    /// 当前配置是否具备跟随条件（不检查兜底轮询开关）。
    private var followReady: Bool {
        guard Preferences.homeLightFollowEnabled,
              Preferences.brightnessEnabled,
              !Preferences.homeLightShortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Preferences.homeLightMax > Preferences.homeLightMin else { return false }
        return true
    }

    @objc private func reconfigure() {
        queue.async { [weak self] in self?.reconfigureLocked() }
    }

    private func stopLocked() {
        timer?.cancel()
        timer = nil
        lastAppliedPercent = nil
    }

    private func reconfigureLocked() {
        stopLocked()
        let name = Preferences.homeLightShortcutName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard Preferences.homeLightFollowEnabled,
              Preferences.brightnessEnabled,
              !name.isEmpty else {
            publish("未启用：打开开关并选择快捷指令")
            return
        }
        guard Preferences.homeLightMax > Preferences.homeLightMin else {
            publish("映射无效：灯亮度上限必须大于下限")
            return
        }

        // 默认只在此刻读一次：开关打开 / 配置变更时同步。事件由系统通知另行触发。
        publish("配置已更新 · 读取灯亮度…")
        pollLocked()

        // 可选兜底：默认关闭，开启后才周期性运行快捷指令（菜单栏会有运行提示）。
        guard Preferences.homeLightPollEnabled else { return }
        let intervalMs = max(1000, Preferences.homeLightPollMs)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(intervalMs), repeating: .milliseconds(intervalMs))
        t.setEventHandler { [weak self] in self?.pollLocked() }
        timer = t
        t.resume()
    }

    // MARK: - 供设置面板调用

    /// 「立即应用」按钮：不等下一次轮询，立刻读一次灯亮度。
    func applyNow() {
        queue.async { [weak self] in self?.pollLocked() }
    }

    /// 刷新快捷指令下拉列表（`shortcuts list`）。
    func refreshShortcutNames() {
        queue.async { [weak self] in
            guard let self else { return }
            let names = Self.runProcess(
                executable: "/usr/bin/shortcuts",
                arguments: ["list"]
            ).stdout
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                // 默认按名称排序：localizedStandardCompare 是本地化自然序，
                // 「指令2」排在「指令10」前面，中文与英文名混排也符合系统习惯。
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            DispatchQueue.main.async { self.shortcutNames = names }
        }
    }

    /// 刷新增设显示器下拉列表。
    func refreshDisplays() {
        let found = DDCController.shared.externalDisplays()
        DispatchQueue.main.async { self.displays = found }
    }

    // MARK: - 核心逻辑

    private func pollLocked() {
        guard !busy else { return }
        busy = true
        defer { busy = false }

        let name = Preferences.homeLightShortcutName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            publish("未选择快捷指令")
            return
        }

        let result = Self.runProcess(executable: "/usr/bin/shortcuts", arguments: ["run", name])
        guard result.status == 0 else {
            let detail = result.stderr
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "\n").last ?? ""
            publish("读取失败：\(detail.isEmpty ? "退出码 \(result.status)" : detail)")
            return
        }
        guard let lamp = Self.firstPercent(in: result.stdout) else {
            let preview = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
            publish("输出中没有 0~100 的数字：\(preview)")
            return
        }

        let lampMin = Preferences.homeLightMin
        let lampMax = Preferences.homeLightMax
        guard lampMax > lampMin else {
            publish("映射无效：灯亮度上限必须大于下限")
            return
        }
        let displayMin = Preferences.homeDisplayMin
        let displayMax = Preferences.homeDisplayMax
        let clampedLamp = min(lampMax, max(lampMin, lamp))
        let ratio = Double(clampedLamp - lampMin) / Double(lampMax - lampMin)
        let percent = Int(round(Double(displayMin) + ratio * Double(displayMax - displayMin)))
        // 关灯即白天：灯亮度为 0 时反转语义，显示器直接给到最大亮度（100%），
        // 不走区间映射。只认灯恰好为 0，不低于下限的其它值仍按正常映射走。
        let zeroToMax = lamp == 0 && Preferences.homeLightZeroToMax
        let target = zeroToMax ? 100 : min(100, max(0, percent))

        // 灯亮度没变时不重复写 DDC，避免 HomeKit 上报抖动造成无意义的写入。
        if lastAppliedPercent != target {
            guard let display = Self.targetDisplay() else {
                publish("灯 \(lamp)%：找不到可控制的外接显示器")
                return
            }
            NativeLevel.brightness.setPercent(target, on: display)
            lastAppliedPercent = target
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let note = zeroToMax ? "（关灯→最亮）" : ""
        publish("灯 \(lamp)% → 显示器 \(target)%\(note) · \(formatter.string(from: Date()))")
        DispatchQueue.main.async { self.lastLampBrightness = lamp }
    }

    /// 目标显示器：偏好里存了稳定键就用那台，否则用光标所在（与亮度键一致）。
    private static func targetDisplay() -> DisplayDevice? {
        let key = Preferences.homeLightDisplayStableKey
        if key.isEmpty { return DisplayResolver.target() }
        return DDCController.shared.externalDisplays().first { $0.stableKey == key }
    }

    /// 从快捷指令输出里取 0~100 的亮度值，兼容「80」「80%」「亮度 80%」等写法。
    /// 优先取带百分号的数字：灯名里可能带数字（如「落地灯组2 80%」），避免取错。
    static func firstPercent(in text: String) -> Int? {
        let range = NSRange(text.startIndex..., in: text)
        func firstMatch(_ pattern: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: range),
                  let swiftRange = Range(match.range(at: 1), in: text),
                  let value = Int(text[swiftRange]),
                  (0...100).contains(value) else { return nil }
            return value
        }
        return firstMatch(#"(?<!\d)(\d{1,3})\s*%"#)
            ?? firstMatch(#"(?<!\d)(\d{1,3})(?!\d)"#)
    }

    private struct ProcessResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    /// 同步执行系统命令，带超时保护：锁屏时快捷指令可能挂起等待解锁，
    /// 不能让工作队列被永久占住（否则后续解锁事件会被 busy 挡掉）。
    private static func runProcess(executable: String, arguments: [String], timeoutSeconds: Double = 15) -> ProcessResult {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err
        do {
            try task.run()
        } catch {
            return ProcessResult(status: -1, stdout: "", stderr: error.localizedDescription)
        }

        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            task.waitUntilExit()
            done.signal()
        }
        let finished = done.wait(timeout: .now() + timeoutSeconds) == .success
        if !finished {
            task.terminate()
            // 给 1 秒宽限等它退出；仍不退出就**不再读管道**——readDataToEndOfFile
            // 是同步阻塞的，进程忽略 SIGTERM 时会把串行工作队列永久占死，
            // 之后所有解锁/唤醒事件都被 busy 挡掉，家庭灯跟随彻底失效。
            _ = done.wait(timeout: .now() + 1)
            return ProcessResult(status: -2, stdout: "", stderr: "读取超时（\(Int(timeoutSeconds)) 秒）")
        }

        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        return ProcessResult(
            status: task.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func publish(_ text: String) {
        DispatchQueue.main.async {
            self.statusText = text
            // 与 #02-1/#02-3 的媒体状态文件一致，便于命令行排查运行时状态。
            try? text.write(toFile: "/tmp/mactoolbox_homelight_status.txt",
                            atomically: true, encoding: .utf8)
        }
    }
}
