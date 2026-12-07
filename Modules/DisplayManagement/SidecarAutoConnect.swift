import AppKit
import SwiftUI
import Darwin
import ObjectiveC.runtime

/// #02-4 解锁自动 Sidecar：解锁 / 唤醒后若没有任何外接显示器，
/// 自动把附近可用的 iPad 连为 Sidecar 扩展屏。
///
/// Sidecar 没有公开 API，走 `SidecarCore` 私有框架 + ObjC runtime 动态调用
/// （全部经 method_getImplementation / unsafeBitCast 精确签名调用，不用 perform 调
/// BOOL/void 方法——perform 假定返回对象，非对象返回会段错误）。
/// 2026-12-04 本机实测：枚举到 iPad14,9（offersAdditionalDisplay=1），
/// `connectToDevice:completion:` 回调无错误，system_profiler 出现 iPad 原生分辨率
/// ——链路成立。**不要调 `-[SidecarDevice status]`**（非对象返回，NSLog %@ 即崩）。
///
/// 触发条件（与 #02-2 音量 / #02-3 Home Assistant 桥的会话事件口径一致）：解锁 / 唤醒 + 按延迟重试
/// （Sidecar 设备发现在解锁后需要时间）+ 在线显示器里没有任何非内建屏
/// （Mac mini 无内建屏：0 台也触发；MacBook Air：仅剩内建屏时触发）。
final class SidecarAutoConnect {
    static let shared = SidecarAutoConnect()
    private init() {}

    private var observersInstalled = false
    private var pendingWork: [DispatchWorkItem] = []
    /// 解锁后依次重试的延迟（秒）：任意一次命中（已连上 / 连接成功）即停。
    private let retryDelays: [Double] = [1.5, 4.0, 8.0]
    /// App 启动（登录项拉起 = 开机登录完成）时的重试：开机后 Sidecar 设备发现更慢，
    /// 间隔放宽。无头 Mac（Mac mini 无显示器）重启后靠这条链路拿回屏幕——
    /// 登录项启动已是技术上可能的最早时机（登录前 App 不在跑）。
    private let launchRetryDelays: [Double] = [2.0, 6.0, 12.0, 20.0, 30.0]

    // MARK: - 生命周期（#02 lifecycleSpec 调用）

    func start() {
        installObservers()
        Diag.log("SidecarAutoConnect：监听已启动（启动/解锁/唤醒且无外接屏时自动连 iPad）")
        // 开机 / 重新登录场景：App 启动本身就是触发点（登录项在登录后拉起）。
        scheduleAttempts(delays: launchRetryDelays)
    }

    func stop() {
        cancelPending()
        if observersInstalled {
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            DistributedNotificationCenter.default().removeObserver(self)
            observersInstalled = false
        }
    }

    private func installObservers() {
        guard !observersInstalled else { return }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(unlockEvent),
                       name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(unlockEvent),
                       name: NSWorkspace.screensDidWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(unlockEvent),
            name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        observersInstalled = true
    }

    @objc private func unlockEvent() {
        guard Preferences.sidecarAutoConnectEnabled else { return }
        scheduleAttempts(delays: retryDelays)
    }

    private func scheduleAttempts(delays: [Double]) {
        cancelPending()
        for delay in delays {
            let work = DispatchWorkItem { [weak self] in
                guard let self, Preferences.sidecarAutoConnectEnabled else { return }
                self.connectIfNoExternalDisplay()
            }
            pendingWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func cancelPending() {
        pendingWork.forEach { $0.cancel() }
        pendingWork.removeAll()
    }

    /// 在线显示器里是否存在非内建屏。内建屏不算外接（合盖后内建屏消失、0 台也算「无」）。
    private var hasExternalDisplay: Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(32, &ids, &count)
        return (0..<Int(count)).contains { CGDisplayIsBuiltin(ids[$0]) == 0 }
    }

    private func connectIfNoExternalDisplay() {
        guard !hasExternalDisplay else { return }
        let targets = Self.sidecarTargets()
        guard let device = targets.first else {
            Diag.log("SidecarAutoConnect：无外接屏，但附近没有可用的 Sidecar 设备")
            return
        }
        let name = Self.stringProp(device, "name") ?? "?"
        Diag.log("SidecarAutoConnect：无外接屏，尝试 Sidecar 连接「\(name)」")
        Self.connect(device)
    }

    // MARK: - SidecarCore 动态调用（精确签名，禁止用 perform 调非对象返回的方法）

    private static let sidecarLib: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_LAZY)

    /// 可连接的 Sidecar 目标（offersAdditionalDisplay=1 的附近设备，含已连接的 iPad）。
    static func sidecarTargets() -> [AnyObject] {
        guard sidecarLib != nil,
              let mgrClass = NSClassFromString("SidecarDisplayManager"),
              boolProp(mgrClass, "isSupported"),
              let mgr = objectProp(mgrClass, "sharedManager"),
              let devices = objectProp(mgr, "devices") as? [AnyObject] else { return [] }
        return devices.filter { boolProp($0, "offersAdditionalDisplay") }
    }

    /// 发起 Sidecar 连接（异步；结果看 Diag 日志与显示器列表，重试由 unlockEvent 兜底）。
    static func connect(_ device: AnyObject) {
        guard sidecarLib != nil,
              let mgrClass = NSClassFromString("SidecarDisplayManager"),
              let mgr = objectProp(mgrClass, "sharedManager") else { return }
        let completion: @convention(block) (AnyObject?) -> Void = { error in
            if let err = error {
                Diag.log("SidecarAutoConnect：连接失败 \(err)")
            } else {
                Diag.log("SidecarAutoConnect：连接成功")
            }
        }
        // @convention(block) 闭包 → ObjC block 对象（薄指针，同宽 bitcast 安全）。
        let blockObject: AnyObject = unsafeBitCast(completion, to: AnyObject.self)
        voidCall2(mgr, "connectToDevice:completion:", device, blockObject)
    }

    /// 判断是否已通过 Sidecar 连接（任一在线显示器来自 Sidecar 会话）。
    static var isConnected: Bool {
        guard sidecarLib != nil,
              let mgrClass = NSClassFromString("SidecarDisplayManager"),
              let mgr = objectProp(mgrClass, "sharedManager"),
              let connected = objectProp(mgr, "connectedDevices") as? [AnyObject] else { return false }
        return !connected.isEmpty
    }

    // MARK: - ObjC runtime 助手

    /// BOOL 返回（实例方法 / 类方法统一：receiver 传实例或 Class 均可）。
    private static func boolProp(_ receiver: AnyObject, _ selName: String) -> Bool {
        let sel = NSSelectorFromString(selName)
        guard let m = class_getInstanceMethod(object_getClass(receiver), sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method_getImplementation(m), to: Fn.self)(receiver, sel)
    }

    /// 对象返回（同上统一）。
    private static func objectProp(_ receiver: AnyObject, _ selName: String) -> AnyObject? {
        let sel = NSSelectorFromString(selName)
        guard let m = class_getInstanceMethod(object_getClass(receiver), sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector) -> AnyObject?
        return unsafeBitCast(method_getImplementation(m), to: Fn.self)(receiver, sel)
    }

    /// 字符串属性的便捷读取。
    static func stringProp(_ receiver: AnyObject, _ selName: String) -> String? {
        objectProp(receiver, selName) as? String
    }

    /// 双参数 void 方法（connectToDevice:completion:）。
    private static func voidCall2(_ receiver: AnyObject, _ selName: String,
                                  _ a1: AnyObject, _ a2: AnyObject) {
        let sel = NSSelectorFromString(selName)
        guard let m = class_getInstanceMethod(object_getClass(receiver), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(receiver, sel, a1, a2)
    }
}

/// #02-4 设置面板。
struct SidecarAutoConnectSettings: View {
    @AppStorage(Preferences.sidecarAutoConnectEnabledKey) private var enabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("解锁时自动连 iPad（Sidecar）", isOn: $enabled)
                .onChange(of: enabled) { _, value in
                    Preferences.setSidecarAutoConnectEnabled(value)
                }
                .help("解锁或唤醒 Mac 后，如果没有外接显示器，自动把附近可用的 iPad 连成 Sidecar 扩展屏。")

            Text("当前状态：\(SidecarAutoConnect.isConnected ? "已连接 Sidecar" : "未连接")")
                .font(.caption).foregroundStyle(.secondary)
            Text("附近设备：\(SidecarAutoConnect.sidecarTargets().compactMap { SidecarAutoConnect.stringProp($0, "name") }.joined(separator: "、").isEmpty ? "无" : SidecarAutoConnect.sidecarTargets().compactMap { SidecarAutoConnect.stringProp($0, "name") }.joined(separator: "、"))")
                .font(.caption).foregroundStyle(.secondary)

            Spacer()
        }
    }
}
