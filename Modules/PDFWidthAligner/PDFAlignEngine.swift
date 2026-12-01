import Foundation
import AppKit
import CoreGraphics
import PDFKit

/// #06 PDF 宽度对齐引擎（原生实现，零外部依赖）。
///
/// 把 PDF 内所有页面按宽度等比放大/缩小到「该 PDF 中最宽页面」的宽度。
/// 全部逻辑编译进 App，不再依赖系统 Python 或 PyMuPDF。
enum PDFAlignEngine {

    // MARK: - 对外结果

    struct Outcome {
        var total = 0
        var ok = 0
        var skipped = 0
        var failed = 0
        var preview: [String] = []
        var details: [String] = []

        var summary: String {
            "共发现 \(total) 个 PDF：完成 \(ok)，跳过 \(skipped)，失败 \(failed)。"
        }

        /// 供文件处理弹窗显示：统计 + 前若干文件预览。
        var displayText: String {
            var lines = [summary]
            lines.append(contentsOf: preview.prefix(12))
            if preview.count > 12 {
                lines.append("……另有 \(preview.count - 12) 个，详见日志：\(logURL.path)")
            }
            return lines.joined(separator: "\n")
        }
    }

    private enum AlignStatus {
        case ok
        case skip
        case encrypted
        case empty
    }

    private static let defaultSuffix = "_对齐宽度"
    private static let skipDirNames: Set<String> = [
        ".git", ".svn", ".hg", "__pycache__", "node_modules", ".workbuddy"
    ]
    private static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/PDF宽度对齐.log")

    // MARK: - 批量入口

    /// 处理命令行传入的路径（文件或文件夹，文件夹递归）。始终返回 Outcome，不抛异常。
    static func process(paths: [String], suffix: String = defaultSuffix, force: Bool = false) -> Outcome {
        let pdfs = collectPDFs(paths: paths, suffix: suffix)
        var outcome = Outcome()
        outcome.total = pdfs.count

        for src in pdfs {
            let out = src.deletingLastPathComponent()
                .appendingPathComponent(src.deletingPathExtension().lastPathComponent + suffix + ".pdf")
            do {
                let status = try alignOne(src: src, out: out, force: force)
                switch status {
                case .ok:
                    outcome.ok += 1
                    outcome.preview.append("✓ \(src.lastPathComponent)")
                    outcome.details.append("[完成] \(src.path) -> \(out.path)")
                case .skip:
                    outcome.skipped += 1
                    outcome.preview.append("– \(src.lastPathComponent)（已存在，跳过）")
                    outcome.details.append("[跳过] \(out.path) 已存在")
                case .encrypted:
                    outcome.failed += 1
                    outcome.preview.append("✗ \(src.lastPathComponent): 文件已加密")
                    outcome.details.append("[失败] \(src.path) -> 文件已加密")
                case .empty:
                    outcome.failed += 1
                    outcome.preview.append("✗ \(src.lastPathComponent): 无页面")
                    outcome.details.append("[失败] \(src.path) -> 无页面")
                }
            } catch {
                outcome.failed += 1
                let reason = "\(type(of: error)): \(error.localizedDescription)"
                outcome.preview.append("✗ \(src.lastPathComponent): \(reason)")
                outcome.details.append("[失败] \(src.path) -> \(reason)")
            }
        }

        writeLog(outcome)
        return outcome
    }

    // MARK: - 收集文件

    private static func collectPDFs(paths: [String], suffix: String) -> [URL] {
        var found: [String: URL] = [:]
        let fm = FileManager.default

        for raw in paths {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            var candidates: [URL] = []
            if isDir.boolValue {
                guard let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }
                for case let item as URL in enumerator {
                    var dir: ObjCBool = false
                    guard fm.fileExists(atPath: item.path, isDirectory: &dir), !dir.boolValue else { continue }
                    // 跳过特定目录名（即使非隐藏）
                    if item.pathComponents.contains(where: { skipDirNames.contains($0) }) { continue }
                    candidates.append(item)
                }
            } else {
                candidates = [url]
            }

            for file in candidates where file.pathExtension.lowercased() == "pdf" {
                // 跳过本工具此前生成的对齐版本，避免套娃处理
                if file.deletingPathExtension().lastPathComponent.hasSuffix(suffix) { continue }
                let key = file.standardizedFileURL.path
                found[key] = file.standardizedFileURL
            }
        }
        return found.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .compactMap { found[$0] }
    }

    // MARK: - 单文件对齐

    private static func alignOne(src: URL, out: URL, force: Bool) throws -> AlignStatus {
        if FileManager.default.fileExists(atPath: out.path) && !force { return .skip }

        guard let doc = PDFDocument(url: src) else {
            throw NSError(domain: "PDFAlignEngine", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF"])
        }
        if doc.isEncrypted { return .encrypted }
        guard doc.pageCount > 0 else { return .empty }

        // 收集每页的渲染尺寸（考虑旋转 90/270 时宽高互换）
        var renderSizes: [CGSize] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else {
                renderSizes.append(.zero)
                continue
            }
            renderSizes.append(renderSize(of: page))
        }
        let maxWidth = renderSizes.map(\.width).max() ?? 0
        guard maxWidth > 0 else { return .empty }

        let result = PDFDocument()
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let size = renderSizes[i]
            guard size.width > 0 else { continue }

            let factor = maxWidth / size.width
            let targetHeight = size.height * factor
            guard let newPage = render(page: page,
                                       width: maxWidth,
                                       height: targetHeight,
                                       factor: factor) else {
                throw NSError(domain: "PDFAlignEngine", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "第 \(i + 1) 页渲染失败"])
            }
            result.insert(newPage, at: result.pageCount)
        }
        guard result.pageCount > 0 else { return .empty }

        // 保留文档元数据
        if let attrs = doc.documentAttributes, !attrs.isEmpty {
            result.documentAttributes = attrs
        }

        // 原子写入：先写临时文件，再替换
        let tmp = out.deletingLastPathComponent()
            .appendingPathComponent(out.deletingPathExtension().lastPathComponent + ".__align_tmp__.pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard result.write(to: tmp) else {
            throw NSError(domain: "PDFAlignEngine", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "临时文件写入失败"])
        }
        if FileManager.default.fileExists(atPath: out.path) {
            _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp, backupItemName: nil,
                                                       options: .usingNewMetadataOnly)
        } else {
            try FileManager.default.moveItem(at: tmp, to: out)
        }
        return .ok
    }

    /// 渲染单页到指定尺寸，返回新的 PDFPage。
    private static func render(page: PDFPage, width: CGFloat, height: CGFloat, factor: CGFloat) -> PDFPage? {
        guard let ref = page.pageRef else { return nil }
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        context.beginPDFPage(nil)
        context.scaleBy(x: factor, y: factor)
        context.drawPDFPage(ref)
        context.endPDFPage()
        context.closePDF()

        guard let one = PDFDocument(data: data as Data),
              let newPage = one.page(at: 0) else { return nil }

        // 复制链接并按同样比例缩放位置
        for annotation in page.annotations where annotation.type == PDFAnnotationSubtype.link.rawValue {
            let original = annotation.bounds
            let scaled = CGRect(x: original.origin.x * factor,
                                y: original.origin.y * factor,
                                width: original.width * factor,
                                height: original.height * factor)
            let link = PDFAnnotation(bounds: scaled, forType: .link, withProperties: nil)
            link.url = annotation.url
            if let dest = annotation.destination {
                let point = dest.point
                link.destination = PDFDestination(page: newPage,
                                                  at: CGPoint(x: point.x * factor, y: point.y * factor))
            }
            newPage.addAnnotation(link)
        }
        return newPage
    }

    /// 页面的实际渲染尺寸（旋转 90° / 270° 时宽高互换）。
    private static func renderSize(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .mediaBox)
        switch page.rotation % 360 {
        case 90, 270:
            return CGSize(width: box.height, height: box.width)
        default:
            return CGSize(width: box.width, height: box.height)
        }
    }

    // MARK: - 日志

    private static func writeLog(_ outcome: Outcome) {
        let stamp = DateFormatter().then {
            $0.dateFormat = "yyyy-MM-dd HH:mm:ss"
        }.string(from: Date())
        var text = "\n===== \(stamp) =====\n"
        text += outcome.details.isEmpty ? "（未发现 PDF）" : outcome.details.joined(separator: "\n")
        text += "\n\(outcome.summary)\n"

        do {
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            if let data = text.data(using: .utf8) { try handle.write(contentsOf: data) }
        } catch {
            try? text.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }
}

private extension DateFormatter {
    func then(_ configure: (DateFormatter) -> Void) -> DateFormatter {
        configure(self)
        return self
    }
}
