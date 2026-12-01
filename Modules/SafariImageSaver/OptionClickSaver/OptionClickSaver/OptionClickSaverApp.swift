import SwiftUI
import SafariServices

@main
struct OptionClickSaverApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { _ in
                    // 扩展弹窗里的「在 Safari 中启用扩展…」会经 URL Scheme 打开这里，
                    // 然后直接跳到 Safari 的扩展设置页。
                    SFSafariApplication.showPreferencesForExtension(withIdentifier: AppSettings.extensionBundleID) { error in
                        if let error = error { debugPrint("打开扩展设置失败: \(error)") }
                    }
                }
        }
        .windowStyle(.automatic)
    }
}
