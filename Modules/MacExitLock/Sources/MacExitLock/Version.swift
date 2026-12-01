import Foundation

/// 读取自 Info.plist 的版本串,形如 "2.0.0 (2)"。
/// 与 build.sh 的 VERSION / CFBundleVersion 保持同步,改版本号只需改 build.sh 一处。
func appVersionString() -> String {
    let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
    let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "?"
    return "\(version) (\(build))"
}
