import Foundation
import AppKit
import Security
import Darwin

/// #08 自签证书管理：生成 / 刷新 / 导出 / 隔空投送。
/// 证书只在本机生成，私钥只存本机，不入库、不上传。
enum WebDAVCertificate {
    static let commonName = "MacToolbox WebDAV"
    static let caCommonName = "MacToolbox WebDAV CA"

    static var directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let url = base.appendingPathComponent("MacToolbox", isDirectory: true)
            .appendingPathComponent("WebDAV", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func url(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    static var keyURL: URL { url("key.pem") }
    /// 站点证书（叶证书，CA:FALSE），只发给 TLS 客户端，不装到手机上。
    static var serverCertURL: URL { url("server.pem") }
    /// 自签根证书（CA:TRUE），导出 / 隔空投送给 iPhone 安装并信任的就是这张。
    static var certURL: URL { url("cert.pem") }
    static var caKeyURL: URL { url("ca-key.pem") }
    static var configURL: URL { url("openssl.cnf") }
    static var caConfigURL: URL { url("openssl-ca.cnf") }
    static var requestURL: URL { url("server.csr") }
    static var p12URL: URL { url("identity.p12") }

    /// 本机所有 IPv4 地址（不含回环），写进 SAN，保证 iPhone 经 VPN 回来的地址能通过主机名校验。
    static var localIPv4Addresses: [String] {
        var result: [String] = []
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return result }
        defer { freeifaddrs(addresses) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let addr = current.pointee.ifa_addr
            if let addr, addr.pointee.sa_family == sa_family_t(AF_INET) {
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var addrIn = sockaddr_in()
                memcpy(&addrIn, UnsafeRawPointer(addr), MemoryLayout<sockaddr_in>.size)
                if inet_ntop(AF_INET, &addrIn.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                    let ip = String(cString: buffer)
                    if ip != "127.0.0.1" && !result.contains(ip) { result.append(ip) }
                }
            }
            cursor = current.pointee.ifa_next
        }
        return result
    }

    private static func runData(_ launchPath: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.launchPath = launchPath
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let stdout = out.fileHandleForReading.readDataToEndOfFile()
        _ = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "WebDAVCertificate", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "openssl 执行失败"])
        }
        return stdout
    }

    private static func run(_ launchPath: String, _ arguments: [String]) throws -> String {
        String(data: try runData(launchPath, arguments), encoding: .utf8) ?? ""
    }

    /// 重新签发证书：自签根证书 + 由它签发的站点证书，把当前所有本机 IP 写进站点证书 SAN。
    /// 站点证书必须是 CA:FALSE：Apple 的信任评估默认不允许把 CA 证书当叶证书用（leafIsCA 开关
    /// 不对 Safari 开放），一张「既是根又是站点」的自签证书会让 iOS 报「连接不安全」然后断线。
    /// 手机上只需安装导出的 cert.pem（根证书）并开启完全信任，站点证书由 TLS 握手自动发送。
    static func regenerate() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let caConfig = """
        [req]
        distinguished_name = dn
        x509_extensions = v3_ca
        prompt = no
        [dn]
        CN = \(caCommonName)
        [v3_ca]
        basicConstraints = critical,CA:TRUE
        keyUsage = critical,keyCertSign,cRLSign
        subjectKeyIdentifier = hash
        """
        let altNames = localIPv4Addresses.enumerated()
            .map { "IP.\($0.offset + 2) = \($0.element)" }.joined(separator: "\n")
        let serverConfig = """
        [req]
        distinguished_name = dn
        req_extensions = v3_req
        prompt = no
        [dn]
        CN = \(commonName)
        [v3_req]
        subjectAltName = @alt_names
        basicConstraints = critical,CA:FALSE
        keyUsage = digitalSignature,keyEncipherment
        extendedKeyUsage = serverAuth
        [alt_names]
        DNS.1 = localhost
        IP.1 = 127.0.0.1
        \(altNames)
        """
        try caConfig.write(to: caConfigURL, atomically: true, encoding: .utf8)
        try serverConfig.write(to: configURL, atomically: true, encoding: .utf8)
        [keyURL, serverCertURL, certURL, caKeyURL, p12URL, requestURL, url("cert.srl")].forEach {
            try? FileManager.default.removeItem(at: $0)
        }

        _ = try run("/usr/bin/openssl", [
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650",
            "-config", caConfigURL.path, "-keyout", caKeyURL.path, "-out", certURL.path
        ])
        _ = try run("/usr/bin/openssl", [
            "req", "-new", "-newkey", "rsa:2048", "-nodes", "-sha256",
            "-config", configURL.path, "-keyout", keyURL.path, "-out", requestURL.path
        ])
        _ = try run("/usr/bin/openssl", [
            "x509", "-req", "-in", requestURL.path,
            "-CA", certURL.path, "-CAkey", caKeyURL.path, "-CAcreateserial",
            "-days", "397", "-sha256",
            "-extfile", configURL.path, "-extensions", "v3_req", "-out", serverCertURL.path
        ])
        WebFilePreferences.resetPassphrase()
        _ = try run("/usr/bin/openssl", [
            "pkcs12", "-export", "-inkey", keyURL.path, "-in", serverCertURL.path,
            "-certfile", certURL.path, "-out", p12URL.path,
            "-passout", "pass:\(WebFilePreferences.p12Passphrase)",
            "-name", commonName
        ])
    }

    /// 取 TLS 身份。证书不存在时自动生成一次。
    ///
    /// 不走 SecPKCS12Import：那条路拿到的私钥由 securityd 代签，曾让 TLS 1.3 握手
    /// 卡在 `SecKeyCreateSignature` 的 mach_msg 上，浏览器一直转圈。
    /// 直接把 PEM 私钥转成内存态 SecKey，签名在本进程完成，稳定得多。
    /// P12 仍然生成，只用于设置页导出 / 隔空投送的兼容路径。
    static func identity() throws -> SecIdentity {
        let required = [certURL, caKeyURL, keyURL, serverCertURL, p12URL]
        if required.contains(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
            try regenerate()
        }
        let keyDER = try runData("/usr/bin/openssl", ["rsa", "-in", keyURL.path, "-outform", "DER"])
        let certDER = try runData("/usr/bin/openssl", ["x509", "-in", serverCertURL.path, "-outform", "DER"])
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(keyDER as CFData,
                                              [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                               kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary,
                                              &error) else {
            throw NSError(domain: "WebDAVCertificate", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "私钥无法读取，点「刷新证书」重试"])
        }
        guard let certificate = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw NSError(domain: "WebDAVCertificate", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "证书无法读取，点「刷新证书」重试"])
        }
        guard let identity = SecIdentityCreate(nil, certificate, key) else {
            throw NSError(domain: "WebDAVCertificate", code: -3,
                          userInfo: [NSLocalizedDescriptionKey: "证书和私钥不匹配，点「刷新证书」重试"])
        }
        return identity
    }

    /// 设置面板展示用：站点证书的有效期 + SAN。手机上装的是根证书，这里展示实际访问用的站点证书。
    static func summary() -> String {
        guard FileManager.default.fileExists(atPath: serverCertURL.path) else { return "还没有证书" }
        let text = (try? run("/usr/bin/openssl", ["x509", "-in", serverCertURL.path, "-noout", "-dates", "-text"])) ?? ""
        let until = text.split(separator: "\n").first { $0.hasPrefix("notAfter=") }
            .map { String($0.dropFirst("notAfter=".count)) } ?? "未知"
        let lines = text.split(separator: "\n").map(String.init)
        var san = ""
        if let index = lines.firstIndex(where: { $0.contains("Subject Alternative Name") }), index + 1 < lines.count {
            san = lines[index + 1].trimmingCharacters(in: .whitespaces)
        }
        return "有效期至 \(until)\n\(san)"
    }

    /// 导出证书到用户选择的位置（只导证书，不含私钥）。
    static func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacToolbox-CA.crt"
        panel.title = "导出证书"
        panel.begin { reply in
            guard reply == .OK, let url = panel.url else { return }
            do {
                if !FileManager.default.fileExists(atPath: serverCertURL.path) { try regenerate() }
                try FileManager.default.copyItem(at: certURL, to: url)
            } catch {
                NSSharingService.alert(title: "导出失败", message: "换个保存位置再试")
            }
        }
    }

    /// 把根证书装进当前用户的钥匙串并设为受信任根，让本机 Safari 直接打开浏览器地址。
    /// 只装 cert.pem（CA:TRUE），不导入私钥，也不用 sudo / AppleScript 提权。
    /// 系统会弹一次信任设置授权框，这是 macOS 的硬性要求，绕不过，只能让用户点「允许」。
    /// 因此整段放后台队列，别在按钮回调里同步等，否则授权期间设置界面会卡死。
    /// 刷新过证书后旧根还留在钥匙串里，先按名字删掉再加，确保只有当前这张被信任。
    /// 回调 nil 表示成功，否则返回给设置页显示的提示。
    static func installOnMac(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do {
                if !FileManager.default.fileExists(atPath: serverCertURL.path) { try regenerate() }
            } catch {
                failure = "证书还没准备好，点「刷新证书」后再试"
            }
            if failure == nil {
                let keychain = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Keychains/login.keychain-db").path
                _ = security(["delete-certificate", "-c", caCommonName, keychain], ignoreFailure: true)
                let added = security(["add-trusted-cert", "-r", "trustRoot", "-k", keychain, certURL.path])
                if !added.ok { failure = "没添加成功，弹出授权时点「允许」再试" }
            }
            let result = failure
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func security(_ arguments: [String], ignoreFailure: Bool = false) -> (ok: Bool, message: String) {
        let process = Process()
        process.launchPath = "/usr/bin/security"
        process.arguments = arguments
        let errorPipe = Pipe()
        let outputPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = outputPipe
        do {
            try process.run()
        } catch {
            return (false, error.localizedDescription)
        }
        let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        _ = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let message = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ok = process.terminationStatus == 0
        return (ok || ignoreFailure, message)
    }

    /// 触发系统隔空投送，把证书文件发到 iPhone。
    static func airdrop() {
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            NSSharingService.alert(title: "隔空投送不可用", message: "先打开蓝牙和隔空投送")
            return
        }
        do {
            if !FileManager.default.fileExists(atPath: serverCertURL.path) { try regenerate() }
            if service.canPerform(withItems: [certURL]) {
                service.perform(withItems: [certURL])
            } else {
                NSSharingService.alert(title: "隔空投送不可用", message: "确认附近设备已打开隔空投送和蓝牙")
            }
        } catch {
            NSSharingService.alert(title: "证书发送失败", message: "再试一次，或改用「导出证书…」")
        }
    }
}

private extension NSSharingService {
    static func alert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
