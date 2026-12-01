import Foundation
import SwiftUI

/// 「忽略的 App」列表的共享状态。01 复位与 02 自适应居中都要用。
/// - Note: 命令行 swiftc 编译（不经 Xcode），新版 SwiftUI 的 `@State` 是需要宏插件的 macro，
///   命令行下会报 `SwiftUIMacros ... not found`。这里用 `ObservableObject` + `@ObservedObject`
///   （普通 property wrapper），行为等价且不依赖宏。单例保证视图重建时状态不丢失。
final class IgnoredAppsStore: ObservableObject {
    static let shared = IgnoredAppsStore()

    @Published var apps: [IgnoredApp] = Preferences.ignoredApps

    /// 设置窗口重新打开时同步一次外部写入（`defaults write` 等）。
    func reload() {
        apps = Preferences.ignoredApps
    }

    /// 勾选 / 取消某一行的某个复选框，并立即落盘。
    func set(_ feature: IgnoreFeature, value: Bool, for bundleID: String) {
        guard let idx = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        switch feature {
        case .adaptiveCenter: apps[idx].skipAdaptiveCenter = value
        case .reset: apps[idx].skipReset = value
        }
        persist()
    }

    func add(_ app: IgnoredApp) {
        guard !apps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        apps.append(app)
        persist()
    }

    func remove(_ id: String) {
        apps.removeAll { $0.bundleID == id }
        persist()
    }

    /// 数组下标修改是否触发 @Published 不确定，显式写盘最稳。
    private func persist() {
        Preferences.setIgnoredApps(apps)
    }
}
