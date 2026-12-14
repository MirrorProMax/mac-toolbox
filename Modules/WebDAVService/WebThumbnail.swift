import Foundation
import AppKit
import QuickLookThumbnailing

/// #08 网页文件浏览器的缩略图生成与缓存。
///
/// 用系统 QuickLook 生成图片 / 视频 / PDF 等文件的缩略图，统一输出 PNG。
/// 主线程不参与：请求在 WebFileServer 的并发队列里用信号量等待回调，
/// 单张最长等 8 秒，超时或不支持的类型返回 nil，前端回退到类型图标。
enum WebThumbnail {
    private static let cache = NSCache<NSString, NSData>()
    private static let edge: CGFloat = 220

    static func png(for url: URL) -> Data? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        let key = "\(url.path)|\(modified)|\(values?.fileSize ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }

        let request = QLThumbnailGenerator.Request(fileAt: url,
                                                   size: CGSize(width: edge, height: edge),
                                                   scale: 2,
                                                   representationTypes: .thumbnail)
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            if let cgImage = representation?.cgImage {
                let bitmap = NSBitmapImageRep(cgImage: cgImage)
                result = bitmap.representation(using: .png, properties: [:])
            }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + 8) == .success, let data = result else { return nil }
        cache.setObject(data as NSData, forKey: key)
        return data
    }
}
