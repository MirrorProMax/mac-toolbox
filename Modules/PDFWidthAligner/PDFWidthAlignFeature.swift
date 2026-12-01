import AppKit
import Foundation

/// 调用随 App 一起打包的 `pdf_width_align.py` 处理拖入的 PDF / 文件夹。
final class PDFWidthAlignFeature: FileFeature {
    let id = "pdf-width-align"
    let title = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let detail = "把 PDF 每页按最宽页等比对齐，输出到原文件同目录"

    func accepts(_ urls: [URL]) -> Bool {
        // 只要有 PDF 文件或文件夹就作为候选；实际过滤在脚本里完成。
        urls.contains { url in
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                return isDir.boolValue || url.pathExtension.lowercased() == "pdf"
            }
            return url.pathExtension.lowercased() == "pdf"
        }
    }

    func run(_ urls: [URL], then: @escaping (FileFeatureResult) -> Void) {
        guard let script = Bundle.main.url(forResource: "pdf_width_align", withExtension: "py") else {
            DispatchQueue.main.async {
                then(.error("缺少组件", "App 内未找到 pdf_width_align.py，请重新构建 App。"))
            }
            return
        }

        let python = Self.findPython()
        let args = [script.path] + urls.map(\.path)

        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: python)
            task.arguments = args
            let out = Pipe()
            task.standardOutput = out
            task.standardError = out

            do {
                try task.run()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let text = String(data: data, encoding: .utf8) ?? ""
                DispatchQueue.main.async {
                    if task.terminationStatus == 0 {
                        then(.ok("PDF 宽度对齐完成", Self.summary(from: text)))
                    } else {
                        then(.error("PDF 宽度对齐失败", Self.summary(from: text)))
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    then(.error("无法启动 Python", "\(error.localizedDescription)\n请先安装 PyMuPDF：python3 -m pip install --user pymupdf"))
                }
            }
        }
    }

    /// 供总设置窗口展示依赖状态。
    static var dependencySummary: String {
        let path = findPython()
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: path)
        probe.arguments = ["-c", "import fitz"]
        let null = FileHandle.nullDevice
        probe.standardOutput = null
        probe.standardError = null
        do {
            try probe.run()
            probe.waitUntilExit()
            if probe.terminationStatus == 0 {
                return "已就绪：\(path)（PyMuPDF 可用）"
            }
        } catch { /* 落到下方提示 */ }
        return "未就绪：\(path) 缺少 PyMuPDF。请执行 python3 -m pip install --user pymupdf"
    }

    /// 找一个带 PyMuPDF 的 python3：先试环境变量指定，再试常见路径。
    private static func findPython() -> String {
        var candidates: [String] = []
        if let custom = ProcessInfo.processInfo.environment["MACTOOLKIT_PYTHON"] {
            candidates.append(custom)
        }
        candidates += ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]

        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: path)
            probe.arguments = ["-c", "import fitz"]
            let null = FileHandle.nullDevice
            probe.standardOutput = null
            probe.standardError = null
            do {
                try probe.run()
                probe.waitUntilExit()
                if probe.terminationStatus == 0 { return path }
            } catch { continue }
        }
        // 兜底交给系统 PATH；脚本会给出明确错误。
        return "/usr/bin/python3"
    }

    /// 从脚本输出里截取摘要（去掉日志路径行，保留统计 + 文件预览）。
    private static func summary(from text: String) -> String {
        let lines = text.split(separator: "\n").map(String.init)
        let useful = lines.filter { !$0.hasPrefix("日志：") && !$0.isEmpty }
        if useful.isEmpty { return "脚本未返回输出。" }
        return useful.prefix(10).joined(separator: "\n")
    }
}
