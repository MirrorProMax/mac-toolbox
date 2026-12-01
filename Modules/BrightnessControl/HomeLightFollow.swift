import Foundation
import AppKit

/// #03 内的「家庭灯亮度跟随」。
///
/// 背景：macOS 普通 AppKit App 无法直接访问 HomeKit —— HomeKit 只在 Mac Catalyst 上
/// 提供，且 `com.apple.developer.homekit` 是受限 entitlement，需要 Apple 开发者
/// 签名与描述文件；本项目是自签名菜单栏 App，不能带该 entitlement。
///
/// 因此采用系统自带的「快捷指令」作为桥：
/// 1. 用户在「快捷指令」里建一条指令，用内置动作「获取家庭状态 / Get the state of Home」
///    读取目标灯（或灯组中的一盏）的「亮度」，并把结果作为该指令的输出（0~100 的数字）；
/// 2. 本服务按设定间隔用 `/usr/bin/shortcuts run <名称>` 读取该输出；
/// 3. 按用户配置的区间把灯亮度线性映射到显示器亮度百分比，走 Core 的平滑 DDC 写入。
///
/// 只从快捷指令「读」，不回写灯，因此不会产生灯 ↔ 显示器的反馈回路。
final class HomeLightFollowService: ObservableObject {
    static let shared = HomeLightFollowService()

    /// 设置面板展示的实时状态。
    @Published private(set) var statusText = "未启用"
    @Published private(set) var lastLampBrightness: Int?
    /// 供设置面板下拉选择的快捷指令名称与外接显示器。
    @Published private(set) var shortcutNames: [String] = []
    @Published private(set) var displays: [DisplayDevice] = []
    /// 快捷指令搜索弹层的状态。放在单例里，避免轮询状态刷新时弹层被重建关闭。
    @Published var shortcutPickerQuery = ""
    @Published var shortcutPickerPresented = false

    private let queue = DispatchQueue(label: "com.example.mactoolkit.homelight", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var observing = false
    private var busy = false
    private var lastAppliedPercent: Int?

    private init() {}

    // MARK: - 生命周期

    /// 由 #03 的 LifecycleSpec 调用。与亮度键接管相互独立：即使按键未接管，
    /// 只要亮度模块启用，跟随仍可工作。
    func start() {
        if !observing {
            NotificationCenter.default.addObserver(
                self, selector: #selector(reconfigure), name: .toolboxHomeLightFollowDidChange, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(reconfigure), name: .toolboxBrightnessDidChange, object: nil)
            observing = true
        }
        queue.async { [weak self] in self?.reconfigureLocked() }
    }

    func stop() {
        if observing {
            NotificationCenter.default.removeObserver(self)
            observing = false
        }
        queue.async { [weak self] in self?.stopLocked() }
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

        let intervalMs = max(300, Preferences.homeLightPollMs)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(intervalMs))
        t.setEventHandler { [weak self] in self?.pollLocked() }
        timer = t
        t.resume()
        publish("等待首次读取…")
        pollLocked()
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
        let target = min(100, max(0, percent))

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
        publish("灯 \(lamp)% → 显示器 \(target)% · \(formatter.string(from: Date()))")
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

    /// 同步执行系统命令。先读到 EOF 再 waitUntilExit，避免管道写满导致死锁。
    private static func runProcess(executable: String, arguments: [String]) -> ProcessResult {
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
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return ProcessResult(
            status: task.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func publish(_ text: String) {
        DispatchQueue.main.async {
            self.statusText = text
            // 与 #03/#04 的媒体状态文件一致，便于命令行排查运行时状态。
            try? text.write(toFile: "/tmp/mactoolkit_homelight_status.txt",
                            atomically: true, encoding: .utf8)
        }
    }
}
