import Foundation

/// #08 网页文件服务的偏好。枚举名改过，但落盘键保留 `webdav*` 历史写法——
/// 改键等于改数据地址，会让已保存的账号、端口、目录静默丢失。
enum WebFilePreferences {
    static let enabledKey = "webdavEnabled"
    static let enabledDefault = false

    static let portKey = "webdavPort"
    static let portDefault = 49160

    static let usernameKey = "webdavUsername"
    static let usernameDefault = ""

    static let passwordKey = "webdavPassword"
    static let passwordDefault = ""

    /// 历史单目录键：保留不动，仅在新键无值时迁移一次。
    static let rootPathKey = "webdavRootPath"
    /// 多个共享目录（2026-12-14 新增）。
    static let sharePathsKey = "webdavSharePaths"
    /// 历史令牌键：2026-12-14 起停用，但键名保留，不删不改，避免动到用户数据地址。
    static let accessTokenKey = "webdavAccessToken"

    static let p12PassphraseKey = "webdavP12Passphrase"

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

    /// 默认共享目录：下载。
    static var defaultRootURL: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    /// 已配置的共享目录路径。首次读取时从历史单目录键迁移，之后只写新键。
    static var sharePaths: [String] {
        get {
            if let saved = UserDefaults.standard.stringArray(forKey: sharePathsKey), !saved.isEmpty {
                return saved
            }
            if let legacy = UserDefaults.standard.string(forKey: rootPathKey), !legacy.isEmpty {
                return [legacy]
            }
            return [defaultRootURL.path]
        }
        set { UserDefaults.standard.set(newValue, forKey: sharePathsKey) }
    }

    /// 当前有效的共享目录。失效路径自动跳过；显示名取目录名，重名加 `-2`、`-3`。
    /// 显示名就是网址第一层（如 `/下载/`），必须稳定且与顺序无关地唯一。
    static var shares: [(name: String, url: URL)] {
        var used = Set<String>()
        let valid: [(name: String, url: URL)] = sharePaths.compactMap { path in
            let url = URL(fileURLWithPath: path)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return nil
            }
            let root = url.standardizedFileURL.resolvingSymlinksInPath()
            let base = root.lastPathComponent.isEmpty ? "共享" : root.lastPathComponent
            var name = base
            var suffix = 2
            while used.contains(name) {
                name = "\(base)-\(suffix)"
                suffix += 1
            }
            used.insert(name)
            return (name, root)
        }
        return valid.isEmpty ? [(defaultRootURL.lastPathComponent, defaultRootURL)] : valid
    }

    /// 兼容旧调用：第一个共享目录。
    static var rootURL: URL { shares.first?.url ?? defaultRootURL }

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
