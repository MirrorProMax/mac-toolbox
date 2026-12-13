import Foundation
import Network
import Security
import AppKit

/// #08 WebDAV 服务：NWListener + TLS 的轻量 HTTP/WebDAV 实现。
/// 只实现 iOS 第三方文件 App 与 macOS「连接服务器」必需的方法。
final class WebDAVServer: ObservableObject {
    static let shared = WebDAVServer()

    @Published private(set) var running = false
    @Published private(set) var message = "未启动"

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "com.example.mactoolbox.webdav", attributes: .concurrent)

    private init() {}

    // MARK: - 生命周期

    func start() {
        stop()
        guard !WebDAVPreferences.username.isEmpty else {
            publish(false, "请先在设置里填写账号")
            return
        }
        guard !WebDAVPreferences.password.isEmpty else {
            publish(false, "请先在设置里填写密码")
            return
        }
        do {
            let identity = try WebDAVCertificate.identity()
            guard let tlsIdentity = sec_identity_create(identity) else {
                publish(false, "证书身份转换失败，请手动刷新证书")
                return
            }
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, tlsIdentity)
            let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
            guard let port = NWEndpoint.Port(rawValue: WebDAVPreferences.port) else {
                publish(false, "端口不合法")
                return
            }
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.any), port: port)
            let newListener = try NWListener(using: params)
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.publish(true, "运行中")
                case .failed(let error):
                    self?.publish(false, "端口不可用：\(error.localizedDescription)")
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
            publish(false, "启动中…")
        } catch {
            publish(false, error.localizedDescription)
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

    var serverURL: String {
        "https://\(WebDAVCertificate.localIPv4Addresses.first ?? "127.0.0.1"):\(WebDAVPreferences.port)/"
    }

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
                let response = self.handle(request)
                connection.send(content: response.serialized, completion: .contentProcessed { _ in
                    if request.method == "HEAD" || request.close { connection.cancel(); return }
                    self.readLoop(connection, buffer)
                })
            } else if complete || error != nil {
                self.connections.removeAll { $0 === connection }
                connection.cancel()
            } else {
                self.readLoop(connection, buffer)
            }
        }
    }

    // MARK: - 认证与路由

    private func authenticated(_ request: HTTPRequest) -> Bool {
        guard let header = request.headers["authorization"], header.hasPrefix("Basic ") else { return false }
        guard let data = Data(base64Encoded: String(header.dropFirst(6))),
              let decoded = String(data: data, encoding: .utf8) else { return false }
        let pair = decoded.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard pair.count == 2 else { return false }
        return pair[0] == WebDAVPreferences.username && pair[1] == WebDAVPreferences.password
    }

    private func handle(_ request: HTTPRequest) -> HTTPResponse {
        guard authenticated(request) else {
            return HTTPResponse(status: 401, reason: "Unauthorized",
                                headers: ["WWW-Authenticate": "Basic realm=\"MacToolbox WebDAV\""])
        }
        switch request.method {
        case "OPTIONS":
            return HTTPResponse(status: 200, reason: "OK", headers: [
                "DAV": "1,2",
                "Allow": "OPTIONS,PROPFIND,GET,HEAD,PUT,DELETE,MKCOL,MOVE,COPY",
                "MS-Author-Via": "DAV"
            ])
        case "PROPFIND":
            return propfind(request)
        case "GET", "HEAD":
            return get(request, headOnly: request.method == "HEAD")
        case "PUT":
            return put(request)
        case "MKCOL":
            return mkcol(request)
        case "DELETE":
            return delete(request)
        case "MOVE", "COPY":
            return transfer(request)
        default:
            return HTTPResponse(status: 405, reason: "Method Not Allowed", headers: ["Allow": "OPTIONS,PROPFIND,GET,HEAD,PUT,DELETE,MKCOL,MOVE,COPY"])
        }
    }

    // MARK: - WebDAV 方法

    private func propfind(_ request: HTTPRequest) -> HTTPResponse {
        guard let path = resolve(request.path), FileManager.default.fileExists(atPath: path.path) else {
            return HTTPResponse(status: 404, reason: "Not Found")
        }
        var entries = [path]
        if request.headers["depth"] != "0",
           let children = try? FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: nil) {
            entries.append(contentsOf: children)
        }
        var xml = ["<?xml version=\"1.0\" encoding=\"utf-8\"?>", "<D:multistatus xmlns:D=\"DAV:\">"]
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let name = entry.lastPathComponent.isEmpty ? "/" : entry.lastPathComponent
            let rel = entry.standardizedFileURL.path.replacingOccurrences(of: WebDAVPreferences.rootURL.standardizedFileURL.path, with: "")
            let href = "/" + rel.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            let size = isDir ? 0 : ((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            xml.append("<D:response><D:href>\(escapeXML(href))</D:href><D:propstat><D:prop>"
                + "<D:resourcetype>\(isDir ? "<D:collection/>" : "")</D:resourcetype>"
                + "<D:displayname>\(escapeXML(name))</D:displayname>"
                + "<D:getcontentlength>\(size)</D:getcontentlength>"
                + "<D:getlastmodified>\(httpDate(modified))</D:getlastmodified>"
                + "<D:getcontenttype>\(isDir ? "httpd/unix-directory" : "application/octet-stream")</D:getcontenttype>"
                + "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>")
        }
        xml.append("</D:multistatus>")
        return HTTPResponse(status: 207, reason: "Multi-Status",
                            headers: ["Content-Type": "application/xml; charset=utf-8"],
                            body: Data(xml.joined(separator: "\r\n").utf8))
    }

    private func get(_ request: HTTPRequest, headOnly: Bool) -> HTTPResponse {
        guard let path = resolve(request.path), (try? path.checkResourceIsReachable()) == true,
              let data = try? Data(contentsOf: path) else {
            return HTTPResponse(status: 404, reason: "Not Found")
        }
        let modified = (try? path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        return HTTPResponse(status: 200, reason: "OK", headers: [
            "Content-Type": "application/octet-stream",
            "Accept-Ranges": "bytes",
            "Last-Modified": httpDate(modified)
        ], body: headOnly ? Data() : data)
    }

    private func put(_ request: HTTPRequest) -> HTTPResponse {
        guard let path = resolve(request.path) else { return HTTPResponse(status: 403, reason: "Forbidden") }
        let existed = FileManager.default.fileExists(atPath: path.path)
        do {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try request.body.write(to: path, options: .atomic)
            return HTTPResponse(status: existed ? 204 : 201, reason: existed ? "No Content" : "Created")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error")
        }
    }

    private func mkcol(_ request: HTTPRequest) -> HTTPResponse {
        guard let path = resolve(request.path) else { return HTTPResponse(status: 403, reason: "Forbidden") }
        if FileManager.default.fileExists(atPath: path.path) { return HTTPResponse(status: 405, reason: "Method Not Allowed") }
        do {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            return HTTPResponse(status: 201, reason: "Created")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error")
        }
    }

    private func delete(_ request: HTTPRequest) -> HTTPResponse {
        guard let path = resolve(request.path), FileManager.default.fileExists(atPath: path.path) else {
            return HTTPResponse(status: 404, reason: "Not Found")
        }
        do {
            try FileManager.default.removeItem(at: path)
            return HTTPResponse(status: 204, reason: "No Content")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error")
        }
    }

    private func transfer(_ request: HTTPRequest) -> HTTPResponse {
        guard let source = resolve(request.path),
              let destHeader = request.headers["destination"],
              let components = URLComponents(string: destHeader),
              let destination = resolve(components.path),
              FileManager.default.fileExists(atPath: source.path) else {
            return HTTPResponse(status: 404, reason: "Not Found")
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            if request.method == "MOVE" {
                try FileManager.default.moveItem(at: source, to: destination)
            } else {
                try FileManager.default.copyItem(at: source, to: destination)
            }
            return HTTPResponse(status: 201, reason: "Created")
        } catch {
            return HTTPResponse(status: 500, reason: "Internal Server Error")
        }
    }

    // MARK: - 工具

    /// 把 URL 路径限制在共享根目录内，防目录穿越。
    private func resolve(_ rawPath: String) -> URL? {
        let decoded = rawPath.removingPercentEncoding ?? rawPath
        let relative = decoded.hasPrefix("/") ? String(decoded.dropFirst()) : decoded
        let root = WebDAVPreferences.rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard candidate == root || candidate.path.hasPrefix(root.path + "/") else { return nil }
        return candidate
    }

    private func escapeXML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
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
