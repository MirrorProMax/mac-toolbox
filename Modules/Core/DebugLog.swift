import Foundation

/// 轻量排障日志：记录 K380 原始 HID 上报与引擎跳档时刻，便于核对长按手感。
/// 只写 /tmp，超过 256KB 自动截断，不影响正常功能。
enum DebugLog {
    private static let path = "/tmp/media_assistant_hid_events.log"
    private static let maxBytes: UInt64 = 256 * 1024

    static func line(_ text: String) {
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        guard let data = "\(stamp) \(text)\n".data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        if let size = try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber,
           size.uint64Value > maxBytes {
            try? Data().write(to: url)
        }
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(data)
            fh.closeFile()
        } else {
            try? data.write(to: url)
        }
    }
}
