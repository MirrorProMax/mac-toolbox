import Foundation

/// #08 网页文件服务的偏好。枚举名改过，但落盘键保留 `webdav*` 历史写法——
/// 改键等于改数据地址，会让已保存的账号、端口、目录静默丢失。
enum WebFilePreferences {
    static let enabledKey = "webdavEnabled"
    static let enabledDefault = false

    static let portKey = "webdavPort"
    static let portDefault = 49152

    static let usernameKey = "webdavUsername"
    static let usernameDefault = ""

    static let passwordKey = "webdavPassword"
    static let passwordDefault = ""

    static let rootPathKey = "webdavRootPath"
    static let p12PassphraseKey = "webdavP12Passphrase"

    /// URL 访问令牌：路径第一段，和账号密码构成双因素。
    static let accessTokenKey = "webdavAccessToken"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? enabledDefault }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var port: UInt16 {
        get {
            let raw = UserDefaults.standard.object(forKey: portKey) as? Int ?? portDefault
            return (1...65535).contains(raw) ? UInt16(raw) : UInt16(portDefault)
        }
        set { UserDefaults.standard.set(Int(newValue), forKey: portKey) }
    }

    static var username: String {
        get { UserDefaults.standard.string(forKey: usernameKey) ?? usernameDefault }
        set { UserDefaults.standard.set(newValue, forKey: usernameKey) }
    }

    static var password: String {
        get { UserDefaults.standard.string(forKey: passwordKey) ?? passwordDefault }
        set { UserDefaults.standard.set(newValue, forKey: passwordKey) }
    }

    /// 共享根目录。未配置时回落到「下载」文件夹。
    static var rootURL: URL {
        get {
            if let path = UserDefaults.standard.string(forKey: rootPathKey), !path.isEmpty {
                let url = URL(fileURLWithPath: path)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    return url
                }
            }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
        }
        set { UserDefaults.standard.set(newValue.path, forKey: rootPathKey) }
    }

    /// 访问令牌，首次读取时自动生成。只存本机，源码里不写死。
    static var accessToken: String {
        get {
            if let token = UserDefaults.standard.string(forKey: accessTokenKey), !token.isEmpty { return token }
            return regenerateToken()
        }
        set { UserDefaults.standard.set(newValue, forKey: accessTokenKey) }
    }

    @discardableResult
    static func regenerateToken() -> String {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(token, forKey: accessTokenKey)
        return token
    }

    /// P12 本地保护口令。随机生成后只存本机 UserDefaults，源码里不写死。
    static var p12Passphrase: String {
        get {
            if let s = UserDefaults.standard.string(forKey: p12PassphraseKey), !s.isEmpty { return s }
            let fresh = UUID().uuidString + UUID().uuidString
            UserDefaults.standard.set(fresh, forKey: p12PassphraseKey)
            return fresh
        }
    }

    static func resetPassphrase() {
        UserDefaults.standard.removeObject(forKey: p12PassphraseKey)
        _ = p12Passphrase
    }
}
