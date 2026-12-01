import Foundation

/// 诊断日志。
///
/// 目的:非开发用户(测试角色)在真机上复现「快速用户切换后 ⌘Q 失效」时,
/// 能把一份带时间戳的事件日志直接取回。日志同时:
/// 1. 追加写入 `~/Library/Logs/MacExitLock/diagnostic.log`(用户可在 Finder 里直接定位);
/// 2. 通过 `NSLog` 输出一份,便于 `log show --predicate 'process == "Mac退出锁"'` 复查。
///
/// 约束:
/// - 写入走私有串行队列,调用方不会被阻塞;
/// - 每条日志独立成行(结尾补 `\n`),便于阅读与按行截断;
/// - 文件超过约 1MB 时**按行**截断,保留尾部完整行,避免从行/UTF-8 字符中间切断;
/// - 时间戳使用本地时区,精确到毫秒。
enum DiagnosticLog {
    /// 日志目录名(位于 `~/Library/Logs/` 下)。
    static let directoryName = "MacExitLock"
    /// 日志文件名。
    static let fileName = "diagnostic.log"
    /// 单文件上限:约 1MB。
    private static let maxBytes = 1_000_000

    /// 串行写入队列:保证多线程(主线程 + tap 线程)写日志时顺序一致、不交错。
    private static let queue = DispatchQueue(label: "com.example.mactoolkit.macexitlock.diagnosticlog")

    /// 日志文件的绝对路径:`~/Library/Logs/MacExitLock/diagnostic.log`。
    static var logFileURL: URL {
        let library = FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask)
            .first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return library
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// 追加一条带时间戳的日志(异步落盘,不阻塞调用线程)。
    /// - Parameter message: 日志正文(不含时间戳,由本方法补齐)。
    static func log(_ message: String) {
        // 同步走一份 NSLog,保证即使文件写入失败也能通过 `log show` 查到。
        NSLog("[MacExitLock] %@", message)
        queue.async {
            writeLine("\(timestamp()) \(message)")
        }
    }

    /// 确保日志文件存在(内容可为空)。用于菜单「打开诊断日志」时,
    /// 即使用户从未触发过任何事件,Finder 也能定位到一个真实文件。
    static func ensureFileExists() {
        queue.sync {
            ensureDirectory()
            let url = logFileURL
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
        }
    }

    // MARK: - 内部实现(仅在串行队列上调用)

    /// 写文件的实际实现:读取现有内容 → 追加「正文 + 换行」→ 超限则**按行**保留尾部 → 原子写回。
    /// - Note: 仅在 `queue` 上调用。
    private static func writeLine(_ line: String) {
        ensureDirectory()
        let url = logFileURL

        // 用 String(decoding:) 读取:即便文件含非法 UTF-8 字节也不会失败丢数据。
        let existingData = (try? Data(contentsOf: url)) ?? Data()
        var content = String(decoding: existingData, as: UTF8.self)
        content.append(line)
        content.append("\n")                       // 每条日志独立成行(修复 246KB/0 换行的缺陷)

        if content.utf8.count > maxBytes {
            content = truncateByLines(content)
        }
        try? Data(content.utf8).write(to: url, options: .atomic)
    }

    /// 按行截断:保留尾部若干**完整行**,避免从行中间 / UTF-8 字符中间切断。
    /// 预算为 maxBytes 的一半;若最后一行本身即超预算,也至少保留它(保证日志非空)。
    /// - Note: 仅在 `queue` 上调用。
    private static func truncateByLines(_ content: String) -> String {
        // content 以 "\n" 结尾,split 会多出一个尾部空串;先去掉结尾换行再切分,
        // 否则该空串会被当成"一行"并提前吃掉预算,导致误清空。
        var body = content
        if body.hasSuffix("\n") { body.removeLast() }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        let budget = maxBytes / 2
        var kept: [Substring] = []
        var bytes = 0
        for line in lines.reversed() {
            let lineBytes = line.utf8.count + 1  // +1 为换行符
            // 至少保留最后一行(kept 为空时无条件收录),之后再按预算截断。
            if !kept.isEmpty && bytes + lineBytes > budget { break }
            kept.append(line)
            bytes += lineBytes
        }
        return kept.reversed().joined(separator: "\n") + "\n"
    }

    /// 确保 `~/Library/Logs/MacExitLock/` 目录存在。
    private static func ensureDirectory() {
        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// 本地时区、毫秒精度的时间戳,形如 `2026-09-23 19:30:12.345`。
    /// - Note: 仅在 `queue` 上调用,`DateFormatter` 非线程安全,串行队列保证安全。
    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f.string(from: Date())
    }
}
