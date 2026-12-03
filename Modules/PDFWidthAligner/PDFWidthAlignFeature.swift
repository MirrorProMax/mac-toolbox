import AppKit
import Foundation

/// 调用随 App 一起编译的 `PDFAlignEngine` 处理拖入的 PDF / 文件夹。
/// 零外部依赖：不需要 Python，也不需要 PyMuPDF。
final class PDFWidthAlignFeature: FileFeature {
    let id = "pdf-width-align"
    let title = "PDF 宽度对齐"
    let symbolName = "rectangle.on.rectangle.angled"
    let detail = "按最宽页等比对齐每页，输出到原目录"

    func accepts(_ urls: [URL]) -> Bool {
        // 只要有 PDF 文件或文件夹就作为候选；实际过滤在引擎里完成。
        urls.contains { url in
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                return isDir.boolValue || url.pathExtension.lowercased() == "pdf"
            }
            return url.pathExtension.lowercased() == "pdf"
        }
    }

    func run(_ urls: [URL], then: @escaping (FileFeatureResult) -> Void) {
        let paths = urls.map(\.path)
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = PDFAlignEngine.process(paths: paths)
            DispatchQueue.main.async {
                if outcome.failed > 0 && outcome.ok == 0 && outcome.skipped > 0 {
                    then(.error("PDF 宽度对齐未成功", outcome.displayText))
                } else if outcome.failed > 0 && outcome.ok == 0 && outcome.skipped == 0 {
                    then(.error("PDF 宽度对齐失败", outcome.displayText))
                } else if outcome.failed > 0 {
                    // 部分成功：不能用「完成」掩盖失败的文件，标题直接点明数量。
                    then(.error("PDF 宽度对齐部分失败（成功 \(outcome.ok) 个，失败 \(outcome.failed) 个）",
                                outcome.displayText))
                } else {
                    then(.ok("PDF 宽度对齐完成", outcome.displayText))
                }
            }
        }
    }
}
