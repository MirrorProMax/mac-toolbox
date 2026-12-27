import Foundation

/// #09 Steam增强 的偏好键与默认值。独立于 Core，键名一经落盘不得修改。
enum SteamPreferences {
    /// #09-1：Steam 主界面失焦时自动最小化。
    static let autoMinimizeKey = "steamAutoMinimizeEnabled"
    static let autoMinimizeDefault = false

    static var autoMinimizeEnabled: Bool {
        guard UserDefaults.standard.object(forKey: autoMinimizeKey) != nil else {
            return autoMinimizeDefault
        }
        return UserDefaults.standard.bool(forKey: autoMinimizeKey)
    }

    static func setAutoMinimizeEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: autoMinimizeKey)
        SteamAutoMinimize.shared.setEnabled(on)
    }
}
