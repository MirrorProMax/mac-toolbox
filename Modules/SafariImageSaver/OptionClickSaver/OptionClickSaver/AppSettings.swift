import Foundation

/// 保存位置的取值。
enum SaveDestination: String {
    case downloads
    case photos

    var displayName: String {
        switch self {
        case .downloads: return "下载文件夹"
        case .photos: return "照片 App"
        }
    }
}

enum AppSettings {
    static let destinationKey = "saveDestination"
    static let extensionBundleID = "com.optionclicksaver.app.extension"
    static let appGroupID = "group.com.optionclicksaver.app"

    /// 用户级存储：App Group 容器在 ~/Library/Group Containers/，重装 App 不会被删除。
    private static var groupDefaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    /// 兜底：扩展沙盒内的标准偏好，仅当 App Group 不可写时使用。
    private static var localDefaults: UserDefaults { .standard }

    /// 探测 App Group 是否真的可读写（拿到实例不等于能写）。
    static var groupAvailable: Bool {
        guard let defaults = groupDefaults else { return false }
        let probeKey = "__ocs_probe__"
        defaults.set("1", forKey: probeKey)
        let ok = defaults.string(forKey: probeKey) == "1"
        defaults.removeObject(forKey: probeKey)
        return ok
    }

    static var destination: SaveDestination {
        get {
            var raw = groupDefaults?.string(forKey: destinationKey)

            // 迁移：旧版本把设置存在扩展本地沙盒里，首次读取时搬到用户级。
            if raw == nil, let legacy = localDefaults.string(forKey: destinationKey),
               SaveDestination(rawValue: legacy) != nil {
                groupDefaults?.set(legacy, forKey: destinationKey)
                groupDefaults?.synchronize()
                raw = legacy
            }

            return SaveDestination(rawValue: raw ?? SaveDestination.downloads.rawValue) ?? .downloads
        }
        set {
            let value = newValue.rawValue
            if let group = groupDefaults {
                group.set(value, forKey: destinationKey)
                group.synchronize()
            }
            localDefaults.set(value, forKey: destinationKey)
            localDefaults.synchronize()
        }
    }
}
