import SwiftUI
import AppKit
import SafariServices

struct ContentView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 46))
                .foregroundStyle(.blue)
                .padding(.bottom, 14)

            Text("请在 Safari 中启用扩展")
                .font(.title2.bold())

            Text("保存位置等所有设置都在 Safari 工具栏的扩展图标里完成。这个 App 只做一件事：提醒你启用扩展。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 10) {
                step("1", "Safari → 设置 → 高级 → 显示 Web 开发者功能")
                step("2", "设置 → 开发者 → 勾选「允许未签名的扩展」")
                step("3", "设置 → 扩展 → 勾选 Option Click Saver")
                step("4", "点工具栏扩展图标，选择默认保存位置")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .padding(.top, 22)

            Button("打开 Safari 扩展设置") {
                openSafariPreferences()
            }
            .controlSize(.large)
            .padding(.top, 22)

            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(width: 450, height: 390)
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.blue))
            Text(text)
                .font(.callout)
        }
    }

    private func openSafariPreferences() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: AppSettings.extensionBundleID) { error in
            if let error = error { debugPrint("打开扩展设置失败: \(error)") }
        }
    }
}
