import Foundation
import SafariServices
import Photos
import AppKit

/// 简化版 Result：错误直接用中文字符串传递，避免 String 不满足 Error 协议。
enum SaveResult<Value> {
    case success(Value)
    case failure(String)
}

@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    private static let maxImageBytes = 60 * 1024 * 1024

    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let userInfo = item.userInfo as? [String: Any],
              let message = userInfo[SFExtensionMessageKey] as? [String: Any] else {
            complete(context, with: failure("无法解析扩展消息"))
            return
        }

        let type = message["type"] as? String ?? ""
        switch type {
        case "getSettings":
            complete(context, with: settingsPayload())

        case "setSettings":
            guard let raw = message["destination"] as? String,
                  let destination = SaveDestination(rawValue: raw) else {
                complete(context, with: failure("无效的保存位置"))
                return
            }
            AppSettings.destination = destination
            guard AppSettings.destination == destination else {
                complete(context, with: failure("设置写入失败：存储不可用"))
                return
            }
            complete(context, with: settingsPayload())

        case "requestPhotoAccess":
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in
                self.complete(context, with: self.settingsPayload())
            }

        case "openPhotosSettings":
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                NSWorkspace.shared.open(url)
            }
            complete(context, with: ["ok": true])

        case "openSafariPreferences":
            openContainerApp()
            complete(context, with: ["ok": true])

        case "openSettings": // 兼容旧版弹窗
            openContainerApp()
            complete(context, with: ["ok": true])

        case "saveImage":
            handleSaveImage(message: message) { result in
                self.complete(context, with: result)
            }

        default:
            complete(context, with: failure("未知请求：\(type)"))
        }
    }

    // MARK: - 消息回复

    private func settingsPayload() -> [String: Any] {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let statusName: String
        switch status {
        case .authorized: statusName = "authorized"
        case .limited: statusName = "limited"
        case .notDetermined: statusName = "notDetermined"
        case .denied: statusName = "denied"
        case .restricted: statusName = "restricted"
        @unknown default: statusName = "unknown"
        }
        return [
            "ok": true,
            "destination": AppSettings.destination.rawValue,
            "photoStatus": statusName,
            "photoGranted": status == .authorized || status == .limited,
            "userLevel": AppSettings.groupAvailable
        ]
    }

    private func complete(_ context: NSExtensionContext, with payload: [String: Any]) {
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: payload]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    private func failure(_ message: String) -> [String: Any] {
        return [
            "ok": false,
            "message": message,
            "destination": AppSettings.destination.rawValue
        ]
    }

    private func openContainerApp() {
        guard let url = URL(string: "optionclicksaver://settings") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - 保存流程

    private func handleSaveImage(message: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard let urlString = message["url"] as? String, !urlString.isEmpty,
              let sourceURL = URL(string: urlString) else {
            completion(failure("图片地址无效"))
            return
        }

        let referer = message["referer"] as? String
        let hint = message["filenameHint"] as? String

        fetchImageData(from: sourceURL, referer: referer) { result in
            switch result {
            case .failure(let error):
                completion(self.failure(error))

            case .success(let (data, mimeType)):
                guard let ext = self.imageExtension(data: data, mimeType: mimeType, url: sourceURL) else {
                    completion(self.failure("下载的内容不是已识别的图片格式"))
                    return
                }
                let baseName = self.sanitizedBase(hint ?? sourceURL.lastPathComponent)
                let destination = AppSettings.destination

                switch destination {
                case .downloads:
                    self.saveToDownloads(data: data, baseName: baseName, ext: ext) { fileResult in
                        switch fileResult {
                        case .success(let fileName):
                            completion([
                                "ok": true,
                                "destination": destination.rawValue,
                                "fileName": fileName
                            ])
                        case .failure(let error):
                            completion(self.failure(error))
                        }
                    }

                case .photos:
                    self.saveToPhotos(data: data, ext: ext) { photoResult in
                        switch photoResult {
                        case .success(let note):
                            completion([
                                "ok": true,
                                "destination": destination.rawValue,
                                "fileName": note
                            ])
                        case .failure(let error):
                            completion(self.failure(error))
                        }
                    }
                }
            }
        }
    }

    // MARK: - 获取图片数据

    private func fetchImageData(from url: URL,
                                referer: String?,
                                completion: @escaping (SaveResult<(Data, String)>) -> Void) {
        if url.scheme?.lowercased() == "data" {
            let absolute = url.absoluteString
            let parts = absolute.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                completion(.failure("Data URL 格式错误"))
                return
            }
            let header = String(parts[0]) // 形如 data:image/png;base64
            let mime = header.dropFirst(5).split(separator: ";").first.map(String.init) ?? "image/jpeg"
            guard let data = Data(base64Encoded: String(parts[1])) else {
                completion(.failure("Data URL 解码失败"))
                return
            }
            guard data.count <= Self.maxImageBytes else {
                completion(.failure("图片超过 60MB，未保存"))
                return
            }
            completion(.success((data, mime)))
            return
        }

        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https" else {
            completion(.failure("不支持的图片地址：\(scheme ?? "未知")"))
            return
        }

        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure("下载失败：\(error.localizedDescription)"))
                return
            }
            guard let data = data else {
                completion(.failure("下载结果为空"))
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                completion(.failure("服务器返回 HTTP \(http.statusCode)，可能是防盗链限制"))
                return
            }
            guard data.count <= Self.maxImageBytes else {
                completion(.failure("图片超过 60MB，未保存"))
                return
            }
            let mime = (response as? HTTPURLResponse)?.mimeType ?? ""
            completion(.success((data, mime)))
        }.resume()
    }

    // MARK: - 格式与文件名

    private func imageExtension(data: Data, mimeType: String, url: URL) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return "jpg" }
        if bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return "png" }
        if String(data: data.prefix(6), encoding: .ascii)?.hasPrefix("GIF") == true { return "gif" }
        if data.count > 12, String(data: data.subdata(in: 8..<12), encoding: .ascii) == "WEBP" { return "webp" }
        if bytes.count >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D { return "bmp" }
        if data.count > 12, String(data: data.subdata(in: 4..<8), encoding: .ascii) == "ftyp" { return "heic" }

        let mime = mimeType.lowercased()
        if mime.hasPrefix("image/") {
            return extensionFromMIME(mime)
        }
        let pathExt = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "tiff", "svg"].contains(pathExt) {
            return pathExt == "jpeg" ? "jpg" : pathExt
        }
        return nil
    }

    private func extensionFromMIME(_ mime: String) -> String {
        if mime.contains("jpeg") { return "jpg" }
        if mime.contains("png") { return "png" }
        if mime.contains("gif") { return "gif" }
        if mime.contains("webp") { return "webp" }
        if mime.contains("svg") { return "svg" }
        if mime.contains("heif") { return "heif" }
        if mime.contains("heic") { return "heic" }
        if mime.contains("bmp") { return "bmp" }
        if mime.contains("tiff") { return "tiff" }
        return "img"
    }

    private func sanitizedBase(_ hint: String) -> String {
        var base = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        base = (base as NSString).lastPathComponent
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: ":/\\?%*|\"<>"))
        base = base.components(separatedBy: invalid).joined(separator: "_")
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count > 80 { base = String(base.prefix(80)) }
        if base.isEmpty { base = "image-\(Int(Date().timeIntervalSince1970))" }
        return base
    }

    // MARK: - 写入下载文件夹

    private func saveToDownloads(data: Data, baseName: String, ext: String,
                                 completion: @escaping (SaveResult<String>) -> Void) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            completion(.failure("找不到下载文件夹"))
            return
        }
        var target = downloads.appendingPathComponent("\(baseName).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent("\(baseName)-\(index).\(ext)")
            index += 1
        }
        do {
            try data.write(to: target, options: .atomic)
            completion(.success(target.lastPathComponent))
        } catch {
            completion(.failure("写入下载文件夹失败：\(error.localizedDescription)"))
        }
    }

    // MARK: - 写入照片 App

    private func saveToPhotos(data: Data, ext: String,
                              completion: @escaping (SaveResult<String>) -> Void) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)

        func createAsset() {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString).\(ext)")
            do {
                try data.write(to: tempURL)
            } catch {
                completion(.failure("写入临时文件失败：\(error.localizedDescription)"))
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempURL)
            }) { success, error in
                try? FileManager.default.removeItem(at: tempURL)
                if success {
                    completion(.success("照片图库"))
                } else {
                    completion(.failure(error?.localizedDescription ?? "照片图库保存失败"))
                }
            }
        }

        switch status {
        case .authorized, .limited:
            createAsset()
        case .notDetermined:
            let handler: (PHAuthorizationStatus) -> Void = { newStatus in
                if newStatus == .authorized || newStatus == .limited {
                    createAsset()
                } else {
                    completion(.failure("照片访问权限被拒绝，请在系统设置中开启"))
                }
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: handler)
        case .denied, .restricted:
            completion(.failure("照片访问权限被拒绝，请在系统设置中开启"))
        @unknown default:
            completion(.failure("照片权限状态未知"))
        }
    }
}
