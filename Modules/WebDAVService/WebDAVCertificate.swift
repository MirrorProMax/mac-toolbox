import Foundation
import AppKit
import Security
import Darwin

/// #08 自签证书管理：生成 / 刷新 / 导出 / 隔空投送。
/// 证书只在本机生成，私钥只存本机，不入库、不上传。
enum WebDAVCertificate {
    static let commonName = "MacToolbox WebDAV"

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
    static var certURL: URL { url("cert.pem") }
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

    /// 重新签发证书：把当前所有本机 IP 写进 SAN，私钥只留本机。
    static func regenerate() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let config = """
        [req]
        distinguished_name = dn
        x509_extensions = v3_req
        prompt = no
        [dn]
        CN = \(commonName)
        [v3_req]
        subjectAltName = @alt_names
        basicConstraints = critical,CA:TRUE
        keyUsage = digitalSignature,keyEncipherment,keyCertSign
        extendedKeyUsage = serverAuth
        [alt_names]
        DNS.1 = localhost
        IP.1 = 127.0.0.1
        \(localIPv4Addresses.enumerated().map { "IP.\($0.offset + 2) = \($0.element)" }.joined(separator: "\n"))
        """
        let configURL = url("openssl.cnf")
        try config.write(to: configURL, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: keyURL)
        try? FileManager.default.removeItem(at: certURL)
        try? FileManager.default.removeItem(at: p12URL)

        _ = try run("/usr/bin/openssl", [
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650",
            "-config", configURL.path, "-keyout", keyURL.path, "-out", certURL.path
        ])
        WebFilePreferences.resetPassphrase()
        _ = try run("/usr/bin/openssl", [
            "pkcs12", "-export", "-inkey", keyURL.path, "-in", certURL.path,
            "-out", p12URL.path, "-passout", "pass:\(WebFilePreferences.p12Passphrase)",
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
        if !FileManager.default.fileExists(atPath: certURL.path) || !FileManager.default.fileExists(atPath: p12URL.path) {
            try regenerate()
        }
        let keyDER = try runData("/usr/bin/openssl", ["rsa", "-in", keyURL.path, "-outform", "DER"])
        let certDER = try runData("/usr/bin/openssl", ["x509", "-in", certURL.path, "-outform", "DER"])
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

    /// 设置面板展示用：有效期 + SAN。
    static func summary() -> String {
        guard FileManager.default.fileExists(atPath: certURL.path) else { return "还没有证书" }
        let text = (try? run("/usr/bin/openssl", ["x509", "-in", certURL.path, "-noout", "-dates", "-text"])) ?? ""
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
        panel.nameFieldStringValue = "MacToolbox-Certificate.crt"
        panel.title = "导出证书"
        panel.begin { reply in
            guard reply == .OK, let url = panel.url else { return }
            do {
                if !FileManager.default.fileExists(atPath: certURL.path) { try regenerate() }
                try FileManager.default.copyItem(at: certURL, to: url)
            } catch {
                NSSharingService.alert(title: "导出失败", message: "换个保存位置再试")
            }
        }
    }

    /// 触发系统隔空投送，把证书文件发到 iPhone。
    static func airdrop() {
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            NSSharingService.alert(title: "隔空投送不可用", message: "先打开蓝牙和隔空投送")
            return
        }
        do {
            if !FileManager.default.fileExists(atPath: certURL.path) { try regenerate() }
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
