import AppKit
import Carbon
import Foundation

/// macOS 27.3 内建亮度键的「受限访问」接管（与 BetterDisplay Limited Access 同原理）：
///
/// 1. 用 `hidutil UserKeyMapping` 把内建亮度键在 HID 层重映射到空闲备用功能键
///    （优先 F14=降 / F15=升）。系统原生亮度快捷键仍绑在 F1/F2，物理键被映射后
///    不再触发，因此内建屏亮度不会变化。
/// 2. 注册 Carbon 全局快捷键监听这些备用键，收到后自己走 LevelKeyEngine + OSD。
/// 3. 停止时只移除自己写入的映射条目，保留用户原有的其它重映射；下次启动也会
///    清理上次强杀遗留的同名条目，做到自愈。
///
/// 仅接管亮度键；音量键与系统输出设备耦合较强，继续走原有媒体键通道。
final class NativeKeyRemap {
    static let shared = NativeKeyRemap()

    /// HID usage 编码 = (usagePage << 28) | usage。
    /// Consumer Control(0x0C) 的 0x6F/0x70 是 Apple 内建键盘亮度 +/- 的标准 usage。
    /// 若在某机型上未命中，可改为键盘页 0x70000003A/0x70000003B（F1/F2 功能键模式）。
    private let sources: [(label: String, src: UInt64)] = [
        ("亮度+", 0xC0000006F),
        ("亮度-", 0xC00000070),
    ]

    /// 备用功能键候选池：(HID usage, Carbon 虚拟键码, 名称)。
    /// 参考 BetterDisplay：优先 F14/F15，其次 F16–F19、F13、F20，尽量把 F20 留给 Raycast 等工具。
    private let candidates: [(usage: UInt64, keyCode: UInt32, name: String)] = [
        (0x65, 107, "F14"),
        (0x66, 109, "F15"),
        (0x67, 103, "F16"),
        (0x68, 111, "F17"),
        (0x69, 113, "F18"),
        (0x6A, 118, "F19"),
        (0x64, 105, "F13"),
        (0x6B, 110, "F20"),
    ]

    private var installedEntries: [(src: UInt64, dst: UInt64)] = []
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var handlerRef: EventHandlerRef?
    private var handlerInstalled = false

    private init() {}

    deinit { uninstall() }

    // MARK: - 公开接口

    func install() {
        guard installedEntries.isEmpty else { return }
        let existing = readMappings()

        // 先剔除上次强杀遗留的同名条目（只删自己的源 + 备用键目标，不碰用户其它映射）。
        let backup = existing.filter { entry in
            !sources.contains { $0.src == entry.src } || !isSpareKey(entry.dst)
        }

        var usedDst = Set(backup.map(\.dst))
        var entries: [(src: UInt64, dst: UInt64, label: String, keyCode: UInt32, name: String)] = []
        // sources 顺序是 亮度+、亮度-；BetterDisplay 习惯 F14=降、F15=升，所以反过来分配。
        for source in sources.reversed() {
            guard let slot = candidates.first(where: { !usedDst.contains(0x70000000 | $0.usage) }) else {
                Diag.log("原生亮度键映射：备用功能键已占满，放弃安装")
                return
            }
            let dst = 0x70000000 | slot.usage
            usedDst.insert(dst)
            entries.append((source.src, dst, source.label, slot.keyCode, slot.name))
        }

        let newArray = backup + entries.map { MappingEntry(src: $0.src, dst: $0.dst) }
        guard writeMappings(newArray) else {
            Diag.log("原生亮度键映射：写入 UserKeyMapping 失败")
            return
        }

        installedEntries = entries.map { ($0.src, $0.dst) }
        installHotKeys(entries)
        let desc = entries.map { "\($0.label)→\($0.name)" }.joined(separator: "，")
        Diag.log("原生亮度键映射：已安装 \(desc)")
    }

    func uninstall() {
        removeHotKeys()
        guard !installedEntries.isEmpty else { return }
        let current = readMappings()
        let restored = current.filter { entry in
            !installedEntries.contains { $0.src == entry.src && $0.dst == entry.dst }
        }
        if restored.count != current.count {
            _ = writeMappings(restored)
        }
        installedEntries.removeAll()
        Diag.log("原生亮度键映射：已还原")
    }

    // MARK: - Carbon 全局快捷键

    private func installHotKeys(_ entries: [(src: UInt64, dst: UInt64, label: String, keyCode: UInt32, name: String)]) {
        guard !handlerInstalled else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 2, &specs, nil, &handlerRef)
        guard status == noErr else {
            Diag.log("原生亮度键映射：InstallEventHandler 失败 \(status)")
            return
        }
        handlerInstalled = true
        hotKeyRefs.removeAll()
        for (index, entry) in entries.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4D544B31), id: UInt32(index)) // "MTK1"
            let rc = RegisterEventHotKey(entry.keyCode, 0, id, GetApplicationEventTarget(), 0, &ref)
            if rc == noErr {
                hotKeyRefs.append(ref)
            } else {
                hotKeyRefs.append(nil)
                Diag.log("原生亮度键映射：注册 \(entry.name) 快捷键失败 \(rc)")
            }
        }
    }

    private func removeHotKeys() {
        for ref in hotKeyRefs {
            if let ref { UnregisterEventHotKey(ref) }
        }
        hotKeyRefs.removeAll()
        if handlerInstalled, let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        handlerInstalled = false
    }

    private let hotKeyHandler: EventHandlerProcPtr = { _, event, _ -> OSStatus in
        guard let event else { return noErr }
        var id = EventHotKeyID()
        let rc = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard rc == noErr else { return noErr }
        let kind = GetEventKind(event)
        // 顺序与 install 时 sources.reversed() 一致：0 = 亮度-，1 = 亮度+
        let direction = id.id == 1 ? 1 : -1
        let engine = LevelKeyEngine.brightness
        guard let display = DisplayResolver.target() ?? DDCController.shared.externalDisplays().first else {
            Diag.log("原生亮度键：无可用外接屏，忽略")
            return noErr
        }
        if kind == UInt32(kEventHotKeyPressed) {
            Diag.log("原生亮度键：\(direction > 0 ? "+" : "-") display=\(display.id)")
            engine.keyDown(direction, on: display)
        } else if kind == UInt32(kEventHotKeyReleased) {
            engine.keyUp(direction)
        }
        return noErr
    }

    // MARK: - UserKeyMapping 读写（走 hidutil，与系统设置等价）

    private struct MappingEntry {
        let src: UInt64
        let dst: UInt64
    }

    private func isSpareKey(_ dst: UInt64) -> Bool {
        candidates.contains { (0x70000000 | $0.usage) == dst }
    }

    private func readMappings() -> [MappingEntry] {
        guard let output = runHidutil(["property", "--get", "UserKeyMapping"]) else { return [] }
        // 输出为多段旧式 plist（多个 RegistryID 会重复同一组映射），实际字段顺序是 Dst 在前：
        //   HIDKeyboardModifierMappingDst = 1879048294;
        //   HIDKeyboardModifierMappingSrc = 51539607663;
        let patterns = [
            #"HIDKeyboardModifierMappingDst\s*=\s*(\d+);\s*HIDKeyboardModifierMappingSrc\s*=\s*(\d+);"#,
            #"HIDKeyboardModifierMappingSrc\s*=\s*(\d+);\s*HIDKeyboardModifierMappingDst\s*=\s*(\d+);"#,
        ]
        let ns = output as NSString
        var seen = Set<String>()
        var result: [MappingEntry] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: output, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges == 3,
                      let a = UInt64(ns.substring(with: match.range(at: 1))),
                      let b = UInt64(ns.substring(with: match.range(at: 2))) else { continue }
                let dst = pattern == patterns[0] ? a : b
                let src = pattern == patterns[0] ? b : a
                let key = "\(src):\(dst)"
                guard seen.insert(key).inserted else { continue }
                result.append(MappingEntry(src: src, dst: dst))
            }
            if !result.isEmpty { break }
        }
        return result
    }

    private func writeMappings(_ entries: [MappingEntry]) -> Bool {
        let items = entries.map {
            "{\"HIDKeyboardModifierMappingSrc\":\($0.src),\"HIDKeyboardModifierMappingDst\":\($0.dst)}" as String
        }
        let json = "{\"UserKeyMapping\":[\(items.joined(separator: ","))]}" as String
        return runHidutil(["property", "--set", json]) != nil
    }

    @discardableResult
    private func runHidutil(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            Diag.log("原生亮度键映射：hidutil 执行失败 \(error.localizedDescription)")
            return nil
        }
    }
}
