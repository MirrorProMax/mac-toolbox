import Foundation
import SwiftUI

/// 「忽略的 App」共享状态。02 复位与 01 自适应居中各看自己的一份列表：
/// 加入列表 = 该功能对此 App 不生效，移除 = 恢复生效，不需要复选框。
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

    func isIgnored(_ app: IgnoredApp, for feature: IgnoreFeature) -> Bool {
        switch feature {
        case .adaptiveCenter: return app.skipAdaptiveCenter
        case .reset: return app.skipReset
        }
    }

    /// 加入某功能的例外列表。已存在则只打开对应标志，不改动另一功能的设置。
    func add(_ app: IgnoredApp, for feature: IgnoreFeature) {
        if let idx = apps.firstIndex(where: { $0.bundleID == app.bundleID }) {
            guard !isIgnored(apps[idx], for: feature) else { return }
            apply(feature, value: true, at: idx)
        } else {
            var new = app
            new.skipAdaptiveCenter = feature == .adaptiveCenter
            new.skipReset = feature == .reset
            apps.append(new)
        }
        persist()
    }

    /// 从某功能的例外列表移除。若该功能已不再被忽略，且另一个功能也不忽略，
    /// 就把整条记录删掉——列表里不留全 false 的空项。
    func remove(_ feature: IgnoreFeature, for bundleID: String) {
        guard let idx = apps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        apply(feature, value: false, at: idx)
        if !apps[idx].skipAdaptiveCenter && !apps[idx].skipReset {
            apps.remove(at: idx)
        }
        persist()
    }

    private func apply(_ feature: IgnoreFeature, value: Bool, at idx: Int) {
        switch feature {
        case .adaptiveCenter: apps[idx].skipAdaptiveCenter = value
        case .reset: apps[idx].skipReset = value
        }
    }

    /// 数组下标修改是否触发 @Published 不确定，显式写盘最稳。
    private func persist() {
        Preferences.setIgnoredApps(apps)
    }

    /// 整表替换（迁移等批量操作用），显式写盘并通知列表视图。
    func replaceAll(_ newApps: [IgnoredApp]) {
        apps = newApps
        persist()
    }
}
