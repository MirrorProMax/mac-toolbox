import CoreAudio
import Foundation

/// 系统默认输出设备的音量读写与变化监听。
/// #02-5 的 HA「显示器音量」实体控制目标 = Mac 当前输出源（扬声器 / HomePod / 耳机…）
/// 的系统音量，而不是某台显示器的 DDC 扬声器。
/// 键盘 / 控制中心 / AirPlay 等任何来源的音量变化都会发 `.toolboxSystemVolumeDidChange`
///（userInfo: percent Int），供桥防抖后同步家庭 App 滑条。
final class SystemVolumeController {
    static let shared = SystemVolumeController()

    private var systemListenerInstalled = false
    /// 当前注册了音量监听的设备（默认输出切换时重挂）。
    private var observedDevice: AudioObjectID = kAudioObjectUnknown
    /// 防抖：VolumeScalar 连发时收敛到末值再发通知。
    private var debounceWork: DispatchWorkItem?
    private var lastPostedPercent: Int?

    private init() {}

    // MARK: - 读写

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

    /// 音量控制元素：优先主元素（master），无主音量的设备（按通道控制）退回通道 1。
    private func volumeElement(of id: AudioObjectID) -> UInt32 {
        func settable(_ element: UInt32) -> Bool {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            var writable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(id, &addr, &writable) == noErr && writable.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return kAudioObjectPropertyElementMain }
        if settable(1) { return 1 }
        return kAudioObjectPropertyElementMain
    }

    private func volumeScalar(of id: AudioObjectID, element: UInt32) -> Float32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var scalar: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &scalar)
        return status == noErr ? scalar : nil
    }

    private func setVolumeScalar(_ v: Float32, on id: AudioObjectID, element: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var value = v
        return AudioObjectSetPropertyData(id, &addr, 0, nil,
                                          UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    private func isMuted(on id: AudioObjectID, element: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &muted) == noErr else { return false }
        return muted != 0
    }

    private func setMuted(_ muted: Bool, on id: AudioObjectID, element: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(id, &addr, 0, nil,
                                          UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    /// 当前默认输出音量百分比（0~100）；读不到（设备无音量概念）返回 nil。
    func volumePercent() -> Int? {
        let id = defaultOutputDevice()
        guard id != kAudioObjectUnknown else { return nil }
        guard let v = volumeScalar(of: id, element: volumeElement(of: id)) else { return nil }
        return min(100, max(0, Int(round(v * 100))))
    }

    /// 写当前默认输出音量。p > 0 时若设备处于静音则顺带解除静音。
    @discardableResult
    func setVolumePercent(_ p: Int) -> Bool {
        let id = defaultOutputDevice()
        guard id != kAudioObjectUnknown else { return false }
        let el = volumeElement(of: id)
        let v = Float32(min(100, max(0, p))) / 100.0
        guard setVolumeScalar(v, on: id, element: el) else { return false }
        if p > 0 && isMuted(on: id, element: el) { _ = setMuted(false, on: id, element: el) }
        return true
    }

    // MARK: - 监听

    func start() {
        installSystemListeners()
        observeCurrentDevice()
    }

    func stop() {
        uninstallDeviceListener()
        if systemListenerInstalled {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                                   &addr, nil, defaultDeviceListener)
            systemListenerInstalled = false
        }
        observedDevice = kAudioObjectUnknown
        debounceWork?.cancel()
        debounceWork = nil
        lastPostedPercent = nil
    }

    private let defaultDeviceListener: AudioObjectPropertyListenerBlock = { _, _ in
        // 默认输出切换（如切到 HomePod）：重挂音量监听并立即同步一次音量。
        // 存储属性闭包无法捕获 self，这里走单例（AudioMonitor 同款写法）。
        DispatchQueue.main.async {
            SystemVolumeController.shared.observeCurrentDevice()
            SystemVolumeController.shared.postVolumeChanged()
        }
    }

    private let volumeListener: AudioObjectPropertyListenerBlock = { _, _ in
        DispatchQueue.main.async { SystemVolumeController.shared.postVolumeChanged() }
    }

    private func installSystemListeners() {
        guard !systemListenerInstalled else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                            &addr, nil, defaultDeviceListener)
        systemListenerInstalled = true
    }

    private func observeCurrentDevice() {
        let id = defaultOutputDevice()
        guard id != kAudioObjectUnknown else { return }
        guard id != observedDevice else { return }
        uninstallDeviceListener()
        var volumeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(id, &volumeAddr, nil, volumeListener)
        AudioObjectAddPropertyListenerBlock(id, &muteAddr, nil, volumeListener)
        observedDevice = id
    }

    private func uninstallDeviceListener() {
        guard observedDevice != kAudioObjectUnknown else { return }
        var volumeAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(observedDevice, &volumeAddr, nil, volumeListener)
        AudioObjectRemovePropertyListenerBlock(observedDevice, &muteAddr, nil, volumeListener)
        observedDevice = kAudioObjectUnknown
    }

    /// 音量变化 → 300ms 防抖 → 发通知（末值为准）。相同百分比不重复发。
    private func postVolumeChanged() {
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let p = self.volumePercent() else { return }
            guard self.lastPostedPercent != p else { return }
            self.lastPostedPercent = p
            NotificationCenter.default.post(
                name: .toolboxSystemVolumeDidChange,
                object: nil,
                userInfo: ["percent": p])
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
