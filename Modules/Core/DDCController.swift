import Foundation
import CoreFoundation
import IOKit
import CoreGraphics

// MARK: - CoreDisplay / IOAVService 私有 C 符号
// DDC/CI 走 Apple Silicon 的 DCPAVServiceProxy (IOAVService I2C)，
// 符号由 CoreDisplay.framework / IOKit.framework 导出（与 waydabber/m1ddc、Wine 相同）。

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?

@_silgen_name("IOAVServiceCopyEDID")
private func IOAVServiceCopyEDID(_ service: CFTypeRef, _ edid: UnsafeMutablePointer<CFData?>) -> IOReturn

@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ offset: UInt32,
                                _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chipAddress: UInt32, _ dataAddress: UInt32,
                                 _ buffer: UnsafeRawPointer, _ size: UInt32) -> IOReturn

private let kChipAddressDefault: UInt32 = 0x37
private let kChipAddressMCDP29XX: UInt32 = 0xB7
private let kInputAddress: UInt32 = 0x51
private let kReadWaitMicros: useconds_t = 50_000
private let kDDCBufferSize = 12

/// VCP 功能码
enum VCPCode {
    static let luminance: UInt8 = 0x10
    static let volume: UInt8 = 0x62
    /// DDC 电源管理（MCCS 0xD6）：0x01=on，0x02=standby（断背光、控制板重启后恢复）。
    /// 仅用于 #02-3 家庭亮度 0% 硬关屏；不用于常规亮度/音量。
    static let power: UInt8 = 0xD6
}

struct DDCValue {
    let current: Int
    let max: Int
}

/// 一台由 #02 管理的显示器：**非 Apple 品牌**、支持 DDC/CI 的外接屏，走 I2C 写 VCP。
///
/// #02 的管辖边界（2026-12-09 用户明确）：只管理「非 Apple 的显示器」。
/// 内建屏、iPad Sidecar（随航 / 连续互通）、以及 Apple 自家外接屏（Studio Display 等）
/// 一律不进本工具的管辖范围——它们的亮度 / 音量由 macOS 原生接管，本工具既不拦键
/// 也不写值。判定集中在 `isManagedByToolbox`，不要在调用处各写一份前缀判断。
struct DisplayDevice {
    let id: CGDirectDisplayID
    let name: String
    let vendor: UInt32
    let serial: UInt32
    /// 跨重启稳定的标识（EDID vendor + serial），用于持久化档位
    let stableKey: String
    let avService: CFTypeRef
    let chip: UInt32

    /// Apple 的 EDID 厂商号恒为 `0x0610`（"APP"）。
    static let appleVendorID: UInt32 = 0x0610

    /// 是否归 #02 管：外接 + 非 Apple 品牌 + 支持 DDC/CI（能走到这里的都是 DDC 屏）。
    ///
    /// 只有这一类屏才接受亮度 / 音量写入，也只有光标落在这一类屏上时按键才被接管；
    /// 其余屏（内建 / Sidecar / Apple 外接）按键一律放行给系统，由 macOS 原生调。
    var isManagedByToolbox: Bool {
        CGDisplayIsBuiltin(id) == 0 && vendor != Self.appleVendorID
    }

    /// 历史遗留的「非 DDC 屏」stableKey 前缀（`V-` 虚拟外接 / `B-` 内建）。
    ///
    /// 2026-12-09 之前 #02 曾把这内屏也纳入亮度联动，给它们存过 min/max/follow。
    /// 现在不再管理这些屏，旧键只用于**从界面上滤掉**（存储不动，避免无谓迁移）。
    static func isLegacyUnmanagedKey(_ key: String) -> Bool {
        key.hasPrefix("V-") || key.hasPrefix("B-")
    }
}

// MARK: - DDC 错误

enum DDCError: Error, LocalizedError {
    case serviceUnavailable
    case displayNotFound(CGDirectDisplayID)
    case writeFailed(IOReturn)
    case readFailed(IOReturn)
    case invalidReply([UInt8])

    var errorDescription: String? {
        switch self {
        case .serviceUnavailable: return "未找到外接显示器的 DDC/CI 服务"
        case .displayNotFound(let id): return "显示器 \(id) 没有可用的 DDC/CI 服务"
        case .writeFailed(let r): return "DDC 写请求失败 (IOReturn=\(r))"
        case .readFailed(let r): return "DDC 读回复失败 (IOReturn=\(r))"
        case .invalidReply(let d): return "DDC 回复无效: " + d.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
    }
}

/// 外接显示器 DDC/CI 控制器（纯 IOKit，无外部工具依赖）。
/// 通过 IOAVServiceCopyEDID 把每个 DCPAVServiceProxy 与 CGDirectDisplayID 精确配对，
/// 因此多显示器时可以对光标所在的那台单独控制。
final class DDCController {
    static let shared = DDCController()

    private var devices: [CGDirectDisplayID: DisplayDevice] = [:]
    private let queue = DispatchQueue(label: "com.example.mactoolbox.mediaassistant.ddc", qos: .userInteractive)

    private init() {}

    // MARK: - 服务发现（必须在 queue 内调用）

    private func refreshDevicesLocked(force: Bool = false) {
        if !force && !devices.isEmpty { return }

        // 1) CoreGraphics 在线显示器（排除内建屏）
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == CGError.success else { return }
        var cgInfo: [CGDirectDisplayID: (vendor: UInt32, serial: UInt32, builtin: Bool)] = [:]
        var externalOrder: [CGDirectDisplayID] = []
        for i in 0..<Int(count) {
            let id = ids[i]
            let builtin = CGDisplayIsBuiltin(id) != 0
            cgInfo[id] = (CGDisplayVendorNumber(id), CGDisplaySerialNumber(id), builtin)
            if !builtin { externalOrder.append(id) }
        }

        // 2) IORegistry 中所有 External 的 DCPAVServiceProxy，读 EDID
        var discovered: [(vendor: UInt32, serial: UInt32, av: CFTypeRef, chip: UInt32)] = []
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { if root != MACH_PORT_NULL { IOObjectRelease(root) } }
        guard root != MACH_PORT_NULL else { return }

        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(root, kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        var nextService = IOIteratorNext(iterator)
        while nextService != MACH_PORT_NULL {
            let service = nextService
            defer { IOObjectRelease(service) }

            let nameBuffer = UnsafeMutablePointer<CChar>.allocate(capacity: 128)
            defer { nameBuffer.deallocate() }
            guard IORegistryEntryGetName(service, nameBuffer) == KERN_SUCCESS,
                  String(cString: nameBuffer) == "DCPAVServiceProxy" else {
                nextService = IOIteratorNext(iterator)
                continue
            }

            guard let locRef = IORegistryEntrySearchCFProperty(service, kIOServicePlane,
                        "Location" as CFString, kCFAllocatorDefault,
                        IOOptionBits(kIORegistryIterateRecursively)),
                  (unsafeBitCast(locRef, to: CFString.self) as String) == "External" else {
                nextService = IOIteratorNext(iterator)
                continue
            }

            guard let av = IOAVServiceCreateWithService(kCFAllocatorDefault, service)?.takeRetainedValue() else {
                nextService = IOIteratorNext(iterator)
                continue
            }

            var edidRef: CFData? = nil
            let edidRet = IOAVServiceCopyEDID(av, &edidRef)
            var vendor: UInt32 = 0
            var serial: UInt32 = 0
            if edidRet == kIOReturnSuccess, let data = edidRef, CFDataGetLength(data) >= 16,
               let bytes = CFDataGetBytePtr(data) {
                vendor = (UInt32(bytes[8]) << 8) | UInt32(bytes[9])
                serial = UInt32(bytes[12]) | (UInt32(bytes[13]) << 8)
                    | (UInt32(bytes[14]) << 16) | (UInt32(bytes[15]) << 24)
            }
            discovered.append((vendor, serial, av, isMCDP29XX(service) ? kChipAddressMCDP29XX : kChipAddressDefault))
            nextService = IOIteratorNext(iterator)
        }

        // 3) 用 EDID vendor+serial 匹配；匹配不到时按顺序兜底配对
        var used = Set<CGDirectDisplayID>()
        var newDevices: [CGDirectDisplayID: DisplayDevice] = [:]
        for (index, info) in discovered.enumerated() {
            var matchedID: CGDirectDisplayID?
            if info.vendor != 0 {
                for id in externalOrder where cgInfo[id]?.vendor == info.vendor && cgInfo[id]?.serial == info.serial {
                    matchedID = id
                    break
                }
            }
            if matchedID == nil, index < externalOrder.count {
                matchedID = externalOrder[index]
            }
            guard let id = matchedID, used.insert(id).inserted else {
                // ARC 管理 CF 对象，丢掉引用即释放
                continue
            }
            let name = "Display \(id)"
            newDevices[id] = DisplayDevice(
                id: id,
                name: name,
                vendor: info.vendor,
                serial: info.serial,
                stableKey: String(format: "%04X-%08X", info.vendor, info.serial),
                avService: info.av,
                chip: info.chip
            )
        }

        // 旧 CF 对象由 ARC 管理，devices 被替换后自动释放
        devices = newDevices
    }

    private func isMCDP29XX(_ proxy: io_service_t) -> Bool {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(proxy, kIOServicePlane, &parent) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(parent) }
        guard let clsUnmanaged = IORegistryEntryCreateCFProperty(parent, "EPICProviderClass" as CFString,
                                                                 kCFAllocatorDefault, 0) else { return false }
        let clsRef: CFTypeRef = clsUnmanaged.takeRetainedValue()
        guard let cls = CFGetTypeID(clsRef) == CFStringGetTypeID() ? (unsafeBitCast(clsRef, to: CFString.self) as String?) : nil else { return false }
        return cls == "AppleDCPMCDP29XX"
    }

    private func deviceLocked(for id: CGDirectDisplayID) throws -> DisplayDevice {
        refreshDevicesLocked()
        if let d = devices[id] {
            // 写入的唯一闸口：不属于 #02 管辖的屏（内建 / Apple 外接）一律视为「没有 DDC 服务」，
            // 上层因此拿不到目标、按键放行给系统，绝不会误写 Apple 屏。
            guard d.isManagedByToolbox else { throw DDCError.displayNotFound(id) }
            return d
        }
        refreshDevicesLocked(force: true)
        guard let d = devices[id] else { throw DDCError.displayNotFound(id) }
        guard d.isManagedByToolbox else { throw DDCError.displayNotFound(id) }
        return d
    }

    // MARK: - DDC 协议

    private func makeReadRequest(_ attr: UInt8) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        data[0] = 0x82; data[1] = 0x01; data[2] = attr
        data[3] = UInt8(0x6E ^ UInt8(kInputAddress & 0xFF) ^ data[0] ^ data[1] ^ data[2])
        return data
    }

    private func makeWriteRequest(_ attr: UInt8, value: UInt16) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 6)
        data[0] = 0x84; data[1] = 0x03; data[2] = attr
        data[3] = UInt8(value >> 8); data[4] = UInt8(value & 0xFF)
        data[5] = UInt8(0x6E ^ UInt8(kInputAddress & 0xFF) ^ data[0] ^ data[1] ^ data[2] ^ data[3] ^ data[4])
        return data
    }

    private func isValidReply(_ data: [UInt8], for attr: UInt8) -> Bool {
        guard data.count >= 11, data[0] == 0x6E, data[1] == 0x88, data[2] == 0x02, data[4] == attr else { return false }
        var checksum: UInt8 = 0x50
        for i in 0..<10 { checksum ^= data[i] }
        return checksum == data[10]
    }

    // MARK: - 公开 API：显示器枚举

    /// #02 管得着的显示器：外接 + 非 Apple 品牌 + 有 DDC/CI。
    /// 内建屏 / iPad Sidecar / Apple 外接屏不在列表里——它们归 macOS 原生。
    func externalDisplays() -> [DisplayDevice] {
        queue.sync {
            refreshDevicesLocked()
            return devices.values.filter { $0.isManagedByToolbox }.sorted { $0.id < $1.id }
        }
    }

    /// 睡眠 / 唤醒后 `IOAVService` 句柄会失效，缓存必须丢弃后重新枚举。
    func invalidate() {
        queue.sync { devices.removeAll() }
    }

    /// 目标显示器：只认光标所在、且归 #02 管辖（外接非 Apple + 有 DDC）的那一台。
    /// 光标在 iPad（Sidecar）/ 内建屏 / Apple 外接屏上时返回 nil——
    /// 按键放行给系统由 macOS 原生调，且**不回退到其它外接显示器**
    /// （2026-12-03：光标不在 X 上时不得调 X）。
    func ddcDisplay(for displayID: CGDirectDisplayID?) -> DisplayDevice? {
        queue.sync {
            refreshDevicesLocked()
            guard let id = displayID, let d = devices[id], d.isManagedByToolbox else { return nil }
            return d
        }
    }

    // MARK: - 公开 API：通用 VCP

    func readVCP(_ code: UInt8, on displayID: CGDirectDisplayID) -> Result<DDCValue, DDCError> {
        queue.sync {
            do {
                let dev = try deviceLocked(for: displayID)
                let req = makeReadRequest(code)
                let w = req.withUnsafeBytes {
                    IOAVServiceWriteI2C(dev.avService, dev.chip, kInputAddress, $0.baseAddress!, UInt32(req.count))
                }
                guard w == kIOReturnSuccess else { logDDCFail("读请求失败", w, on: displayID); return .failure(.writeFailed(w)) }
                usleep(kReadWaitMicros)
                var reply = [UInt8](repeating: 0, count: kDDCBufferSize)
                let r = reply.withUnsafeMutableBytes {
                    IOAVServiceReadI2C(dev.avService, dev.chip, kInputAddress, $0.baseAddress!, UInt32(kDDCBufferSize))
                }
                guard r == kIOReturnSuccess else { logDDCFail("读回复失败", r, on: displayID); return .failure(.readFailed(r)) }
                if !isValidReply(reply, for: code) {
                    // DDC 偶发乱回复（显示器尚未准备好）；重试一次再判定失败。
                    usleep(kReadWaitMicros)
                    let w2 = req.withUnsafeBytes {
                        IOAVServiceWriteI2C(dev.avService, dev.chip, kInputAddress, $0.baseAddress!, UInt32(req.count))
                    }
                    guard w2 == kIOReturnSuccess else { return .failure(.writeFailed(w2)) }
                    usleep(kReadWaitMicros)
                    var retry = [UInt8](repeating: 0, count: kDDCBufferSize)
                    let r2 = retry.withUnsafeMutableBytes {
                        IOAVServiceReadI2C(dev.avService, dev.chip, kInputAddress, $0.baseAddress!, UInt32(kDDCBufferSize))
                    }
                    guard r2 == kIOReturnSuccess else { return .failure(.readFailed(r2)) }
                    guard isValidReply(retry, for: code) else { return .failure(.invalidReply(retry)) }
                    let retryMax = (UInt16(retry[6]) << 8) | UInt16(retry[7])
                    let retryCur = (UInt16(retry[8]) << 8) | UInt16(retry[9])
                    return .success(DDCValue(current: Int(retryCur), max: Int(retryMax)))
                }
                let max = (UInt16(reply[6]) << 8) | UInt16(reply[7])
                let cur = (UInt16(reply[8]) << 8) | UInt16(reply[9])
                return .success(DDCValue(current: Int(cur), max: Int(max)))
            } catch let e as DDCError {
                return .failure(e)
            } catch {
                return .failure(.serviceUnavailable)
            }
        }
    }

    /// 轻量写 VCP：一次 I2C 写，不做读回校验（连发专用）
    func writeVCPOnly(_ code: UInt8, value: Int, on displayID: CGDirectDisplayID) -> Result<Int, DDCError> {
        queue.sync {
            do {
                let dev = try deviceLocked(for: displayID)
                let req = makeWriteRequest(code, value: UInt16(Swift.max(0, Swift.min(value, 0xFFFF))))
                let ret = req.withUnsafeBytes {
                    IOAVServiceWriteI2C(dev.avService, dev.chip, kInputAddress, $0.baseAddress!, UInt32(req.count))
                }
                guard ret == kIOReturnSuccess else {
                    logDDCFail("写失败", ret, on: displayID)
                    return .failure(.writeFailed(ret))
                }
                return .success(value)
            } catch let e as DDCError {
                logDDCFail("写目标缺失：\(e.localizedDescription)", 0, on: displayID)
                return .failure(e)
            } catch {
                logDDCFail("写异常", 0, on: displayID)
                return .failure(.serviceUnavailable)
            }
        }
    }

    /// DDC 失败诊断日志（限频 5 秒一条：追赶循环 20ms 一写，不限频会刷屏）。
    private static var lastFailLogTime: TimeInterval = 0
    private func logDDCFail(_ what: String, _ result: IOReturn, on id: CGDirectDisplayID) {
        let now = Date().timeIntervalSince1970
        guard now - Self.lastFailLogTime > 5 else { return }
        Self.lastFailLogTime = now
        Diag.log("DDC：\(what) display=\(id) IOReturn=0x\(String(result, radix: 16))")
    }

    func setVCP(_ code: UInt8, value: Int, on displayID: CGDirectDisplayID) -> Result<DDCValue, DDCError> {
        switch readVCP(code, on: displayID) {
        case .failure(let e): return .failure(e)
        case .success(let v):
            let clamped = Swift.max(0, Swift.min(value, v.max))
            switch writeVCPOnly(code, value: clamped, on: displayID) {
            case .failure(let e): return .failure(e)
            case .success: return readVCP(code, on: displayID)
            }
        }
    }
}
