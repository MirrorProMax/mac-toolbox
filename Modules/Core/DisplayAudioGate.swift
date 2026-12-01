import Foundation
import CoreAudio
import CoreGraphics

/// 判定「当前默认音频输出设备」是否就是某台显示器（经 HDMI/DisplayPort 回传音频）。
///
/// 只有匹配时才接管音量键去调显示器 DDC 音量；否则把按键放行给系统，
/// 让系统去调真正的输出设备（HomePod / AirPods / 扬声器等）。
///
/// macOS 为显示器音频设备生成的 UID 含 EDID 标识，本机实测：
///   显示器 vendor=0x61A9(25001) model=0x27A1(10145)
///   音频 UID  = XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
/// 即 UID 前 4 位是大端 vendor，接下来 4 位是 model 的小端字节序。
enum DisplayAudioGate {

    // MARK: - 对外接口

    /// 默认输出是否属于指定显示器。
    static func isDisplayOutput(_ display: DisplayDevice) -> Bool {
        let output = currentOutput()
        return matches(uid: output.uid, name: output.name, display: display)
    }

    /// 纯函数版本：便于命令行注入假的 UID/名称自测，不依赖实际音频设备。
    static func matches(uid: String, name: String, display: DisplayDevice) -> Bool {
        let uidUpper = uid.uppercased()

        // 1) UID 中的 EDID vendor（4 位十六进制，大端）
        let vendorHex = String(format: "%04X", display.vendor)
        let model = CGDisplayModelNumber(display.id)
        // 2) model 按小端字节序写成十六进制：0x27A1 -> "A127"
        let modelLEHex = String(format: "%02X%02X", model & 0xFF, (model >> 8) & 0xFF)

        let uidVendorOK = vendorHex != "0000" && uidUpper.contains(vendorHex)
        let uidModelOK = modelLEHex != "0000" && uidUpper.contains(modelLEHex)
        if uidVendorOK && (uidModelOK || modelLEHex == "0000") { return true }

        // 3) 名称兜底：显示器名与音频设备名互相包含（本地化名称可能不同）
        let audioName = normalize(name)
        let displayName = normalize(DisplayResolver.name(for: display.id))
        guard audioName.count >= 4, displayName.count >= 4 else { return false }
        return audioName == displayName || audioName.contains(displayName) || displayName.contains(audioName)
    }

    /// 当前默认输出的可读信息，用于状态文件与排障。
    static func currentOutput() -> (name: String, uid: String) {
        let id = defaultOutputDevice()
        return (readString(id, kAudioObjectPropertyName) ?? "未知",
                readString(id, AudioObjectPropertySelector(kAudioDevicePropertyDeviceUID)) ?? "")
    }

    // MARK: - CoreAudio 底层

    private static func defaultOutputDevice() -> AudioObjectID {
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

    private static func readString(_ id: AudioObjectID,
                                   _ selector: AudioObjectPropertySelector) -> String? {
        guard id != kAudioObjectUnknown else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var ref: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &ref) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value = ref else { return nil }
        return value as String
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }
}
