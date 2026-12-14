import Foundation
import Network
import Security
import AppKit

/// #08 网页文件服务：NWListener + TLS 的 HTTPS 文件浏览 / 上传下载服务。
///
/// 客户端是 iPhone Safari（或任意浏览器），不需要「文件」App 支持 WebDAV：
/// 访问 `https://<IP>:<端口>/`，Safari 弹出 Basic Auth 输账号密码，
/// 之后页面列出所有共享文件夹；点进去可浏览、下载、PUT 上传、删除和新建文件夹。
/// 安全由 HTTPS（自签证书）+ Basic Auth 账号密码构成。2026-12-14 起去掉 URL 令牌：
/// 能连到端口的人已受 TLS 与账号密码两层约束，令牌只是冗余的隐藏入口。
final class WebFileServer: ObservableObject {
    static let shared = WebFileServer()

    @Published private(set) var running = false
    @Published private(set) var message = "已停止"

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "com.example.mactoolbox.webfile", attributes: .concurrent)

    private init() {}

    // MARK: - 生命周期

    func start() {
        stop()
        guard !WebFilePreferences.username.isEmpty else {
            publish(false, "先填写账号")
            return
        }
        guard !WebFilePreferences.password.isEmpty else {
            publish(false, "先填写密码")
            return
        }
        do {
            let identity = try WebDAVCertificate.identity()
            guard let tlsIdentity = sec_identity_create(identity) else {
                publish(false, "证书无法使用，点「刷新证书」重试")
                return
            }
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, tlsIdentity)
            let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            guard let port = NWEndpoint.Port(rawValue: WebFilePreferences.port) else {
                publish(false, "端口无效，改用 1 到 65535")
                return
            }
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.any), port: port)
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.publish(true, "已启动")
                case .failed:
                    self?.publish(false, "端口被占用，换个端口")
                case .cancelled:
                    self?.publish(false, "已停止")
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            newListener.start(queue: queue)
            listener = newListener
            publish(false, "启动中")
        } catch {
            publish(false, "启动失败，点「刷新证书」重试")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections { connection.cancel() }
        connections.removeAll()
        publish(false, "已停止")
    }

    func restart() {
        stop()
        start()
    }

    private func publish(_ running: Bool, _ message: String) {
        DispatchQueue.main.async {
            self.running = running
            self.message = message
        }
    }

    /// 原始文件地址：根目录与其他 App 按路径取文件都走这里，保持历史行为不变。
    var serverURL: String {
        let host = WebDAVCertificate.localIPv4Addresses.first ?? "127.0.0.1"
        return "https://\(host):\(WebFilePreferences.port)/"
    }

    /// 网页文件浏览器地址：同一个服务、同一套账号密码，只是换了一个页面。
    var browserURL: String { serverURL + "web/" }

    // MARK: - 连接与 HTTP 读取

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.connections.removeAll { $0 === connection }
                connection.cancel()
            }
        }
        connection.start(queue: queue)
        readLoop(connection, Data())
    }

    private func readLoop(_ connection: NWConnection, _ initial: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = initial
            if let data, !data.isEmpty { buffer.append(data) }
            if let request = HTTPRequest.parse(&buffer) {
                switch self.route(request) {
                case .response(let response):
                    connection.send(content: response.serialized, completion: .contentProcessed { _ in
                        if request.close { connection.cancel(); return }
                        self.readLoop(connection, buffer)
                    })
                case .stream(let url, let request):
                    self.sendFile(url, request, connection) {
                        self.readLoop(connection, buffer)
                    }
                }
            } else if complete || error != nil {
                self.connections.removeAll { $0 === connection }
                connection.cancel()
            } else {
                self.readLoop(connection, buffer)
            }
        }
    }

    // MARK: - 路由

    private enum Route {
        case response(HTTPResponse)
        case stream(URL, HTTPRequest)
    }

    private func route(_ request: HTTPRequest) -> Route {
        guard authenticated(request) else {
            return .response(HTTPResponse(status: 401, reason: "Unauthorized",
                                          headers: ["WWW-Authenticate": "Basic realm=\"Mac 工具箱文件服务\""],
                                          body: Data("请输入账号密码".utf8)))
        }
        switch request.method {
        case "OPTIONS":
            return .response(HTTPResponse(status: 200, reason: "OK", headers: [
                "Allow": "GET,HEAD,PUT,DELETE,MKCOL,OPTIONS"
            ]))
        case "GET", "HEAD":
            // `/web/…` 是页面命名空间，不参与文件解析，老地址原样保留给其他 App。
            if request.path == "/web" {
                return .response(HTTPResponse(status: 302, reason: "Found",
                                              headers: ["Location": "/web/"]))
            }
            if request.path.hasPrefix("/web/") {
                return webRoute(request)
            }
            guard let resolved = resolve(request.path) else {
                return .response(HTTPResponse(status: 403, reason: "Forbidden"))
            }
            // 根路径：只列共享文件夹，不做文件操作。
            if resolved.shareName == nil {
                let html = rootHTML()
                return .response(HTTPResponse(status: 200, reason: "OK",
                                              headers: ["Content-Type": "text/html; charset=utf-8"],
                                              body: request.method == "HEAD" ? Data() : Data(html.utf8)))
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.target.path, isDirectory: &isDirectory) else {
                return .response(HTTPResponse(status: 404, reason: "Not Found",
                                              body: Data("文件不存在或已被移走".utf8)))
            }
            if isDirectory.boolValue {
                let html = directoryHTML(directory: resolved.target, requestPath: request.path,
                                         shareName: resolved.shareName ?? "")
                return .response(HTTPResponse(status: 200, reason: "OK",
                                              headers: ["Content-Type": "text/html; charset=utf-8"],
                                              body: request.method == "HEAD" ? Data() : Data(html.utf8)))
            }
            return .stream(resolved.target, request)
        case "PUT":
            return .response(put(request))
        case "MKCOL":
            return .response(mkcol(request))
        case "DELETE":
            return .response(delete(request))
        default:
            return .response(HTTPResponse(status: 405, reason: "Method Not Allowed",
                                          headers: ["Allow": "GET,HEAD,PUT,DELETE,MKCOL,OPTIONS"]))
        }
    }

    private func authenticated(_ request: HTTPRequest) -> Bool {
        guard let header = request.headers["authorization"], header.hasPrefix("Basic ") else { return false }
        guard let data = Data(base64Encoded: String(header.dropFirst(6))),
              let decoded = String(data: data, encoding: .utf8) else { return false }
        let pair = decoded.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard pair.count == 2 else { return false }
        return pair[0] == WebFilePreferences.username && pair[1] == WebFilePreferences.password
    }

    // MARK: - 网页文件浏览器

    /// `/web/` 列共享文件夹，`/web/<共享名>/<子目录>/` 列目录；
    /// `/web/api/list/…` 给分栏视图按需取某一层的 JSON。都不碰老地址的文件路由。
    private func webRoute(_ request: HTTPRequest) -> Route {
        if request.path.hasPrefix("/web/api/list") {
            return webAPIRoute(request)
        }
        if request.path.hasPrefix("/web/api/thumb/") {
            return webThumbnailRoute(request)
        }
        let suffix = String(request.path.dropFirst("/web".count))
        if suffix.isEmpty || suffix == "/" {
            return .response(webPageResponse(title: "共享文件夹", data: webRootData(),
                                             head: request.method == "HEAD"))
        }
        let trimmed = suffix.hasSuffix("/") ? String(suffix.dropLast()) : suffix
        guard let resolved = resolve(trimmed), resolved.shareName != nil else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.target.path, isDirectory: &isDirectory) else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        if !isDirectory.boolValue {
            // 手敲文件地址时跳回原始路径；页面里的文件卡片本来就指向那里。
            return .response(HTTPResponse(status: 302, reason: "Found", headers: ["Location": trimmed]))
        }
        guard let data = webDirectoryData(resolved) else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        return .response(webPageResponse(title: data["title"] as? String ?? "文件服务",
                                         data: data, head: request.method == "HEAD"))
    }

    private func webAPIRoute(_ request: HTTPRequest) -> Route {
        let suffix = String(request.path.dropFirst("/web/api/list".count))
        let data: [String: Any]
        if suffix.isEmpty || suffix == "/" {
            data = webRootData()
        } else {
            let trimmed = suffix.hasSuffix("/") ? String(suffix.dropLast()) : suffix
            guard let resolved = resolve(trimmed), let payload = webDirectoryData(resolved) else {
                return .response(HTTPResponse(status: 404, reason: "Not Found"))
            }
            data = payload
        }
        return .response(HTTPResponse(status: 200, reason: "OK",
                                      headers: ["Content-Type": "application/json; charset=utf-8",
                                                "Cache-Control": "no-store"],
                                      body: Data(browserJSON(data).utf8)))
    }

    /// `/web/api/thumb/<共享名>/<文件路径>` 输出 PNG 缩略图，给列表 / 图标 / 分栏当预览。
    /// 路径照旧过 resolve 做共享目录约束，且只接受文件，不生成目录缩略图。
    private func webThumbnailRoute(_ request: HTTPRequest) -> Route {
        let suffix = String(request.path.dropFirst("/web/api/thumb".count))
        guard !suffix.isEmpty,
              let resolved = resolve(suffix),
              resolved.shareName != nil else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.target.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        guard let png = WebThumbnail.png(for: resolved.target) else {
            return .response(HTTPResponse(status: 404, reason: "Not Found"))
        }
        return .response(HTTPResponse(status: 200, reason: "OK",
                                      headers: ["Content-Type": "image/png",
                                                "Cache-Control": "public, max-age=86400"],
                                      body: request.method == "HEAD" ? Data() : png))
    }

    private func webRootData() -> [String: Any] {
        let entries: [[String: Any]] = WebFilePreferences.shares.map { share in
            ["name": share.name + "/", "isDir": true, "size": "", "sizeValue": -1,
             "modified": "", "dateValue": 0,
             "href": "/web/" + encodedPathComponent(share.name) + "/",
             "kind": "folder", "thumb": ""]
        }
        return ["title": "共享文件夹",
                "crumbs": [["name": "共享文件夹", "href": "/web/"]],
                "entries": entries]
    }

    /// 目录数据与页面共用一份：图标 / 列表用首屏内嵌 JSON，分栏走同一个结构的 API。
    private func webDirectoryData(_ resolved: Resolved) -> [String: Any]? {
        guard let shareName = resolved.shareName else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.target.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }

        let shareHref = "/web/" + encodedPathComponent(shareName) + "/"
        var crumbs: [[String: Any]] = [
            ["name": "共享文件夹", "href": "/web/"],
            ["name": shareName, "href": shareHref]
        ]
        var walking = ""
        for part in resolved.relative.split(separator: "/") where !part.isEmpty {
            walking += encodedPathComponent(String(part)) + "/"
            crumbs.append(["name": String(part), "href": shareHref + walking])
        }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: resolved.target,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        )) ?? []
        let sorted = children.sorted { lhs, rhs in
            let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if lDir != rDir { return lDir }
            return lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
        }
        let rawBase = "/" + encodedPathComponent(shareName) + "/" + walking
        let entries: [[String: Any]] = sorted.map { url in
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let dir = values?.isDirectory ?? false
            let fileSize = values?.fileSize ?? 0
            let modification = values?.contentModificationDate ?? Date()
            let encoded = encodedPathComponent(name)
            return ["name": name + (dir ? "/" : ""),
                    "isDir": dir,
                    "size": dir ? "" : byteCount(fileSize),
                    "sizeValue": dir ? -1 : fileSize,
                    "modified": dir ? "" : dateText(modification),
                    "dateValue": modification.timeIntervalSince1970,
                    "href": dir ? shareHref + walking + encoded + "/" : rawBase + encoded,
                    "kind": dir ? "folder" : mediaKind(url),
                    "thumb": dir ? "" : "/web/api/thumb" + rawBase + encoded]
        }
        return ["title": shareName + (walking.isEmpty ? "" : "/" + resolved.relative),
                "crumbs": crumbs, "entries": entries, "uploadBase": rawBase]
    }

    private func webPageResponse(title: String, data: [String: Any], head: Bool) -> HTTPResponse {
        var page = data
        page.removeValue(forKey: "title")
        let html = WebBrowserPage.render(title: title, json: browserJSON(page))
        return HTTPResponse(status: 200, reason: "OK",
                             headers: ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"],
                             body: head ? Data() : Data(html.utf8))
    }

    /// 把 `<` 写成 `\u003c`，避免文件名里的 `</script>` 提前闭合页面脚本块。
    private func browserJSON(_ object: [String: Any]) -> String {
        guard let raw = try? JSONSerialization.data(withJSONObject: object, options: []),
              let text = String(data: raw, encoding: .utf8) else { return "{}" }
        return text.replacingOccurrences(of: "<", with: "\\u003c")
    }

    private func encodedPathComponent(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? text
    }

    private func mediaKind(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v", "mov", "webm", "avi", "mkv": return "video"
        case "mp3", "m4a", "aac", "wav", "flac", "aiff": return "audio"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "image"
        case "pdf": return "pdf"
        default: return "file"
        }
    }

    // MARK: - 文件操作

    private func put(_ request: HTTPRequest) -> HTTPResponse {
        guard let resolved = resolve(request.path), resolved.shareName != nil && !resolved.relative.isEmpty else {
            return HTTPResponse(status: 405, reason: "Method Not Allowed")
        }
        let path = resolved.target
        let existed = FileManager.default.fileExists(atPath: path.path)
        do {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try request.body.write(to: path, options: .atomic)
            return HTTPResponse(status: existed ? 204 : 201, reason: existed ? "No Content" : "Created")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error",
                                body: Data("无法写入，检查磁盘空间或权限".utf8))
        }
    }

    private func mkcol(_ request: HTTPRequest) -> HTTPResponse {
        guard let resolved = resolve(request.path), resolved.shareName != nil && !resolved.relative.isEmpty else {
            return HTTPResponse(status: 405, reason: "Method Not Allowed")
        }
        let path = resolved.target
        if FileManager.default.fileExists(atPath: path.path) {
            return HTTPResponse(status: 405, reason: "Method Not Allowed")
        }
        do {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            return HTTPResponse(status: 201, reason: "Created")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error")
        }
    }

    /// 删除一律移到废纸篓，永不永久删除。这是服务端硬约束，不依赖前端确认。
    private func delete(_ request: HTTPRequest) -> HTTPResponse {
        guard let resolved = resolve(request.path), resolved.shareName != nil && !resolved.relative.isEmpty,
              FileManager.default.fileExists(atPath: resolved.target.path) else {
            return HTTPResponse(status: 404, reason: "Not Found")
        }
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: resolved.target, resultingItemURL: &resulting)
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error",
                                body: Data("无法移到废纸篓，稍后再试".utf8))
        }
        // 保险：接口没抛错但原文件还在，按失败处理，绝不回退到永久删除。
        if FileManager.default.fileExists(atPath: resolved.target.path) {
            return HTTPResponse(status: 500, reason: "Internal Server Error",
                                body: Data("无法移到废纸篓，稍后再试".utf8))
        }
        return HTTPResponse(status: 204, reason: "No Content")
    }

    /// GET 文件走分块流式发送，不把整个文件读进内存；支持单段 Range 用于续传。
    private func sendFile(_ url: URL, _ request: HTTPRequest,
                          _ connection: NWConnection, done: @escaping () -> Void) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = values?.contentModificationDate ?? Date()
        var status = 200
        var reason = "OK"
        var start: Int64 = 0
        var end = Int64(size) - 1
        if let range = request.headers["range"], range.hasPrefix("bytes=") {
            let spec = String(range.dropFirst(6))
            let pieces = spec.split(separator: "-", maxSplits: 1)
            if pieces.count == 2,
               let requestedStart = Int64(pieces[0]),
               requestedStart >= 0, requestedStart < Int64(size) {
                start = requestedStart
                if let requestedEnd = Int64(pieces[1]), requestedEnd >= start, requestedEnd < Int64(size) {
                    end = requestedEnd
                }
                status = 206
                reason = "Partial Content"
            }
        }
        let length = max(0, Int(end - start + 1))
        var headers: [String: String] = [
            "Content-Type": contentType(for: url),
            "Content-Disposition": "inline",
            "Accept-Ranges": "bytes",
            "Last-Modified": httpDate(modified)
        ]
        if status == 206 { headers["Content-Range"] = "bytes \(start)-\(end)/\(size)" }
        let response = HTTPResponse(status: status, reason: reason, headers: headers)
        // Content-Length 由 HTTPResponse 按 body 长度填；这里 body 为空，需要显式覆盖。
        var headData = response.serialized
        if let range = headData.range(of: Data("Content-Length: 0\r\n".utf8)) {
            headData.replaceSubrange(range, with: Data("Content-Length: \(length)\r\n".utf8))
        }
        connection.send(content: headData, completion: .contentProcessed { [weak self] error in
            guard self != nil else { return }
            if error != nil { connection.cancel(); return }
            if request.method == "HEAD" || length == 0 { done(); return }
            guard let handle = try? FileHandle(forReadingFrom: url) else { done(); return }
            if start > 0 { try? handle.seek(toOffset: UInt64(start)) }
            var remaining = length
            func pump() {
                guard remaining > 0 else {
                    try? handle.close()
                    done()
                    return
                }
                let chunk = (try? handle.read(upToCount: min(64 * 1024, remaining))) ?? Data()
                if chunk.isEmpty {
                    try? handle.close()
                    done()
                    return
                }
                remaining -= chunk.count
                connection.send(content: chunk, completion: .contentProcessed { error in
                    if error != nil {
                        try? handle.close()
                        connection.cancel()
                        return
                    }
                    pump()
                })
            }
            pump()
        })
    }

    // MARK: - 目录页面

    /// 根页面：只列共享文件夹，点进去才是具体目录。
    private func rootHTML() -> String {
        let rows = WebFilePreferences.shares.map { share -> String in
            let encoded = share.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? share.name
            return "<tr><td><a href=\"/\(encoded)/\">\(escapeHTML(share.name))/</a></td><td>\(escapeHTML(share.url.path))</td></tr>"
        }.joined()
        let content = rows.isEmpty ? "<tr><td>还没有共享文件夹，先在 Mac 设置里添加</td></tr>" : rows
        return """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>共享文件夹</title>
        <style>
        body{font:15px -apple-system,BlinkMacSystemFont,sans-serif;margin:18px;color:#222}
        h1{font-size:18px}table{border-collapse:collapse;width:100%}
        td{padding:8px 6px;border-bottom:1px solid #eee;word-break:break-all}
        </style></head><body>
        <h1>共享文件夹</h1>
        <table>\(content)</table>
        </body></html>
        """
    }

    private func directoryHTML(directory: URL, requestPath: String, shareName: String) -> String {
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])) ?? []
        let sorted = entries.sorted { lhs, rhs in
            let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if lDir != rDir { return lDir }
            return lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
        }
        let base = requestPath.hasSuffix("/") ? requestPath : requestPath + "/"
        let relative = PathComponents.relative(in: base)
        var rows = ["<tr><td colspan=\"3\"><a href=\"../\">返回上级</a></td></tr>"]
        for entry in sorted {
            let name = entry.lastPathComponent
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            let href = encoded + (isDir ? "/" : "")
            let display = escapeHTML(name) + (isDir ? "/" : "")
            let size = isDir ? "—" : byteCount((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            rows.append("<tr><td><a href=\"\(href)\">\(display)</a></td><td>\(size)</td><td>\(dateText(modified)) <button class=\"del\" data-name=\"\(escapeHTML(name))\">移到废纸篓</button></td></tr>")
        }
        if rows.count == 1 {
            rows.append("<tr><td colspan=\"3\">空文件夹</td></tr>")
        }
        return """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>文件服务</title>
        <style>
        body{font:15px -apple-system,BlinkMacSystemFont,sans-serif;margin:18px;color:#222}
        h1{font-size:18px}h2{font-size:15px;margin-top:24px}
        table{border-collapse:collapse;width:100%}td{padding:8px 6px;border-bottom:1px solid #eee;word-break:break-all}
        button{padding:5px 10px;margin-left:6px}input{padding:6px;max-width:70%}
        #status{color:#b00;min-height:20px}
        </style></head><body>
        <h1>文件服务</h1>
        <p>目录：\(escapeHTML(shareName))/\(escapeHTML(relative))</p>
        <table>\(rows.joined())</table>
        <h2>上传文件</h2>
        <input type="file" id="file" multiple><button id="upload">上传</button>
        <h2>新建文件夹</h2>
        <input id="folder" placeholder="文件夹名"><button id="mkdir">创建</button>
        <p id="status"></p>
        <script>
        const base = location.href;
        const status = document.getElementById('status');
        function urlFor(name, isFolder) {
          return new URL(encodeURIComponent(name) + (isFolder ? '/' : ''), base).href;
        }
        async function run(task) {
          status.textContent = '处理中';
          try { await task(); location.reload(); }
          catch (e) { status.textContent = e.message; }
        }
        document.getElementById('upload').onclick = () => run(async () => {
          const files = document.getElementById('file').files;
          if (!files.length) throw new Error('先选择文件');
          for (const f of files) {
            const r = await fetch(urlFor(f.name, false), {method:'PUT', body:f});
            if (!r.ok) throw new Error(f.name + ' 上传失败，检查磁盘空间后再试');
          }
        });
        document.getElementById('mkdir').onclick = () => run(async () => {
          const name = document.getElementById('folder').value.trim();
          if (!name) throw new Error('先输入文件夹名');
          const r = await fetch(urlFor(name, true), {method:'MKCOL'});
          if (!r.ok) throw new Error(name + ' 创建失败，换个名字再试');
        });
        document.querySelectorAll('.del').forEach(b => b.onclick = () => {
          if (!confirm('将「' + b.dataset.name + '」移到废纸篓？')) return;
          run(async () => {
            const r = await fetch(urlFor(b.dataset.name, false), {method:'DELETE'});
            if (!r.ok) throw new Error(b.dataset.name + ' 移入废纸篓失败，稍后再试');
          });
        });
        </script></body></html>
        """
    }

    // MARK: - 工具

    private struct Resolved {
        let shareName: String?
        let target: URL
        let relative: String
    }

    /// 把 `/<共享名>/<子路径>` 解析到对应共享目录内，含符号链接解析，防目录穿越。
    /// 根路径（没有共享名）只用于展示共享列表，shareName 为 nil。
    private func resolve(_ rawPath: String) -> Resolved? {
        let decoded = rawPath.removingPercentEncoding ?? rawPath
        let parts = decoded.split(separator: "/", omittingEmptySubsequences: false)
        let name = parts.count >= 2 ? String(parts[1]) : ""
        if name.isEmpty {
            let root = WebFilePreferences.defaultRootURL
            return Resolved(shareName: nil, target: root, relative: "")
        }
        guard let share = WebFilePreferences.shares.first(where: { $0.name == name }) else { return nil }
        let relative = parts.dropFirst(2).joined(separator: "/")
        let root = share.url
        let target = relative.isEmpty ? root
            : root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard target == root || target.path.hasPrefix(root.path + "/") else { return nil }
        return Resolved(shareName: share.name, target: target, relative: relative)
    }

    /// 媒体要给出正确类型，Safari 才会内联播放而不是下载；其余保持二进制流。
    private func contentType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp4": return "video/mp4"
        case "m4v": return "video/x-m4v"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mkv": return "video/x-matroska"
        case "avi": return "video/x-msvideo"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "aac": return "audio/aac"
        case "wav": return "audio/wav"
        case "flac": return "audio/flac"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "webp": return "image/webp"
        case "pdf": return "application/pdf"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func byteCount(_ value: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(value))
    }
}

/// 从 `/<共享名>/<子路径>` 里取出共享内的相对路径；根路径返回空串。
private enum PathComponents {
    static func relative(in rawPath: String) -> String {
        let decoded = rawPath.removingPercentEncoding ?? rawPath
        let parts = decoded.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return "" }
        let relative = parts.dropFirst(2).joined(separator: "/")
        return relative == "." ? "" : relative
    }
}

// MARK: - 轻量 HTTP 报文

private struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    var close: Bool { (headers["connection"] ?? "").lowercased() == "close" }

    static func parse(_ buffer: inout Data) -> HTTPRequest? {
        guard let separator = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: buffer[..<separator.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).lowercased()] = String(line[line.index(after: colon)...])
                .trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = separator.upperBound
        guard buffer.count >= bodyStart + length else { return nil }
        let body = Data(buffer[bodyStart..<(bodyStart + length)])
        buffer.removeSubrange(..<(bodyStart + length))
        return HTTPRequest(method: String(parts[0]), path: String(parts[1]), headers: headers, body: body)
    }
}

private struct HTTPResponse {
    let status: Int
    let reason: String
    var headers: [String: String] = [:]
    var body: Data = Data()

    var serialized: Data {
        var all = headers
        all["Content-Length"] = String(body.count)
        all["Connection"] = "keep-alive"
        var text = "HTTP/1.1 \(status) \(reason)\r\n"
        for (key, value) in all { text += "\(key): \(value)\r\n" }
        text += "\r\n"
        var data = Data(text.utf8)
        data.append(body)
        return data
    }
}
