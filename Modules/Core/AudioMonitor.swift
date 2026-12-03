import Foundation
import CoreAudio
import AVFoundation
import AppKit

/// HomePod「仅恢复型」监听器。
/// 语义与 Lua 版一致：只有当目标设备曾是默认输出 → 掉线 → 重新出现，才自动切回；
/// 用户手动切走（目标仍在线）时放弃恢复意图，不抢回。
final class AudioMonitor {
    static let shared = AudioMonitor()

    private let targetName: String
    private var wasTarget: Bool
    private var gone: Bool
    private var busy = false
    private var listenersInstalled = false

    private let defaults = UserDefaults.standard
    private let keyWasTarget = "hp_wasTarget"
    private let keyGone = "hp_gone"

    /// 状态变化回调（用于刷新菜单栏 tooltip）。
    var onStateChanged: ((String) -> Void)?

    private init(targetName: String = "HomePod") {
        self.targetName = targetName
        self.wasTarget = UserDefaults.standard.bool(forKey: "hp_wasTarget")
        self.gone = UserDefaults.standard.bool(forKey: "hp_gone")
    }

    deinit { removeListeners() }

    // MARK: - 生命周期

    func start() {
        installListeners()
        scheduleCheck(reason: "启动", delay: 1.0)
    }

    func stop() { removeListeners() }

    // MARK: - CoreAudio 属性读取

    private func defaultOutputDevice() -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &address, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : AudioObjectID(kAudioObjectUnknown)
    }

    private func deviceName(_ deviceID: AudioObjectID) -> String? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &nameRef) { ptr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let name = nameRef else { return nil }
        return name as String
    }

    private func allOutputDeviceIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),
                                             &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var outSize: UInt32 = 0
            return AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &outSize) == noErr
        }
    }

    private func findTarget() -> AudioObjectID? {
        let ids = allOutputDeviceIDs()
        // 优先精确匹配
        for id in ids where deviceName(id) == targetName { return id }
        // 再包含匹配
        for id in ids {
            if let name = deviceName(id), name.contains(targetName) { return id }
        }
        return nil
    }

    private func setDefaultOutput(_ deviceID: AudioObjectID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = deviceID
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &address, 0, nil,
                                                UInt32(MemoryLayout<AudioObjectID>.size), &id)
        if status != noErr {
            NSLog("工具箱媒体: 切换默认输出失败 status=\(status)")
        }
    }

    // MARK: - 监听器

    private let defaultOutputListener: AudioObjectPropertyListenerBlock = { _, _ in
        AudioMonitor.shared.scheduleCheck(reason: "输出设备变化", delay: 0.4)
    }
    private let deviceListListener: AudioObjectPropertyListenerBlock = { _, _ in
        AudioMonitor.shared.scheduleCheck(reason: "设备列表变化", delay: 0.4)
    }

    private func installListeners() {
        guard !listenersInstalled else { return }
        var addr1 = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var addr2 = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr1, nil, defaultOutputListener)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr2, nil, deviceListListener)
        listenersInstalled = true

        // 唤醒 / 解锁兜底（延迟 2 秒等 Wi-Fi / AirPlay 发现）
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(wakeOrUnlock), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(wakeOrUnlock), name: NSWorkspace.screensDidWakeNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(wakeOrUnlock), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    private func removeListeners() {
        guard listenersInstalled else { return }
        var addr1 = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var addr2 = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr1, nil, defaultOutputListener)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr2, nil, deviceListListener)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        listenersInstalled = false
    }

    @objc private func wakeOrUnlock() {
        scheduleCheck(reason: "唤醒/解锁", delay: 2.0)
    }

    // MARK: - 状态机

    private var debounceWork: DispatchWorkItem?

    func scheduleCheck(reason: String, delay: Double = 0.4) {
        // 收敛到主线程串行执行：调用方有 CoreAudio 内部线程、通知（主线程）、
        // 自身 dispatchAfter 三路并发，直接操作 debounceWork 会竞争导致防抖失效。
        DispatchQueue.main.async { [weak self] in
            self?.debounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.check(reason: reason) }
            self?.debounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func saveState() {
        defaults.set(wasTarget, forKey: keyWasTarget)
        defaults.set(gone, forKey: keyGone)
        onStateChanged?(statusText)
    }

    var statusText: String {
        if gone { return "HomePod掉线" }
        if wasTarget { return "HomePod在线" }
        return "未接管"
    }

    private func check(reason: String) {
        guard !busy else { return }
        busy = true
        defer { busy = false }

        let currentID = defaultOutputDevice()
        let currentName = deviceName(currentID)
        let target = findTarget()
        let isTarget = currentName.map { $0 == targetName || $0.contains(targetName) } ?? false

        if isTarget {
            wasTarget = true
            gone = false
        } else {
            if target == nil {
                if wasTarget && !gone { NSLog("工具箱媒体: HomePod已断开 (\(reason))，当前: \(currentName ?? "nil")") }
                if wasTarget { gone = true }
            } else {
                if gone {
                    NSLog("工具箱媒体: HomePod重新出现，自动切回 (\(reason))")
                    setDefaultOutput(target!)
                    gone = false
                    wasTarget = true
                } else if wasTarget {
                    NSLog("工具箱媒体: 检测到手动切换输出，放弃恢复意图 (\(reason)): \(currentName ?? "nil")")
                    wasTarget = false
                }
            }
        }
        saveState()
    }

    /// 菜单手动触发：立即切回目标设备。
    func switchToTargetManually() -> Bool {
        guard let target = findTarget() else { return false }
        setDefaultOutput(target)
        return true
    }

    // MARK: - #07 解锁连 HomePod 的公开接口

    /// 当前所有输出设备名（去重、按名称排序）。
    func allOutputDeviceNames() -> [String] {
        let names = allOutputDeviceIDs().compactMap { deviceName($0) }
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 按名称切默认输出：精确匹配优先，其次包含匹配。找不到返回 false。
    @discardableResult
    func switchToDevice(named name: String) -> Bool {
        let ids = allOutputDeviceIDs()
        let id = ids.first { deviceName($0) == name }
            ?? ids.first { deviceName($0)?.contains(name) == true }
        guard let id else { return false }
        setDefaultOutput(id)
        return true
    }
}
