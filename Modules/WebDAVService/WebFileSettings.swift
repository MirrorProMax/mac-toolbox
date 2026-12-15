import SwiftUI
import AppKit

/// 设置面板的本地状态。命令行 swiftc 下 @State 宏不可用，统一用 ObservableObject。
final class WebFileSettingsState: ObservableObject {
    static let shared = WebFileSettingsState()

    @Published var certSummary = ""
    @Published var sharePaths: [String] = []
    @Published var notice = ""

    private init() { refresh() }

    func refresh() {
        certSummary = WebDAVCertificate.summary()
        sharePaths = WebFilePreferences.sharePaths
    }
}

struct WebFileSettings: View {
    @AppStorage(WebFilePreferences.enabledKey) private var enabled = WebFilePreferences.enabledDefault
    @AppStorage(WebFilePreferences.portKey) private var port = WebFilePreferences.portDefault
    @AppStorage(WebFilePreferences.usernameKey) private var username = WebFilePreferences.usernameDefault
    @AppStorage(WebFilePreferences.passwordKey) private var password = WebFilePreferences.passwordDefault

    @ObservedObject private var server = WebFileServer.shared
    @ObservedObject private var state = WebFileSettingsState.shared

    private let portFormatter = integerFormatter(min: 1, max: 65535)

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
            GroupBox("账号") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("自己设置，和 Mac 登录密码无关")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("用户名")
                        Spacer()
                        TextField("例如 myfiles", text: $username)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                            .onChange(of: username) { _, _ in if server.running { server.restart() } }
                    }
                    HStack {
                        Text("密码")
                        Spacer()
                        SecureField("自设密码", text: $password)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                            .onChange(of: password) { _, _ in if server.running { server.restart() } }
                    }
                }
                .padding(8)
            }

            GroupBox("服务") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("允许浏览器访问共享文件夹", isOn: $enabled)
                        .onChange(of: enabled) { _, newValue in
                            newValue ? server.start() : server.stop()
                        }
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(server.message)
                            .foregroundStyle(server.running ? .green : .secondary)
                    }
                    NumberRow("端口", value: $port, formatter: portFormatter, unit: "",
                              help: "默认 49160，被占用时换一个")
                        .onChange(of: port) { _, _ in
                            if server.running { server.restart() }
                        }
                }
                .padding(8)
            }

            GroupBox("访问地址") {
                VStack(alignment: .leading, spacing: 10) {
                    addressRow("网页文件浏览器（可播放视频）", server.browserURL)
                    addressRow("文件地址（给其他 App 用）", server.serverURL)
                }
                .padding(8)
            }

            GroupBox("共享文件夹") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(state.sharePaths.enumerated()), id: \.offset) { index, path in
                        HStack {
                            Text(path)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                                .textSelection(.enabled)
                            Spacer()
                            Button("移除") {
                                var paths = WebFilePreferences.sharePaths
                                guard paths.indices.contains(index) else { return }
                                paths.remove(at: index)
                                WebFilePreferences.sharePaths = paths
                                state.refresh()
                            }
                        }
                    }
                    HStack {
                        Button("添加文件夹…") { chooseShares() }
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("证书") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.certSummary)
                        .font(.caption)
                        .textSelection(.enabled)
                    HStack {
                        Button("刷新证书") { refreshCertificate() }
                        Button("导出证书…") { WebDAVCertificate.export() }
                        Button("隔空投送") { WebDAVCertificate.airdrop() }
                    }
                    HStack {
                        Button("添加到 Mac") { installCertificateOnMac() }
                        Text("装到本机钥匙串，弹出授权时点允许")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("iPhone 装导出的根证书，并在证书信任设置里开启完全信任")
                        .font(.caption).foregroundStyle(.secondary)
                    if !state.notice.isEmpty {
                        Text(state.notice).font(.caption).foregroundStyle(.green)
                    }
                }
                .padding(8)
            }

            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { state.refresh() }
    }

    @ViewBuilder
    private func addressRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Spacer()
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                }
            }
        }
    }

    private func chooseShares() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = WebFilePreferences.rootURL
        panel.begin { reply in
            guard reply == .OK else { return }
            var paths = WebFilePreferences.sharePaths
            for url in panel.urls where !paths.contains(url.path) {
                paths.append(url.path)
            }
            WebFilePreferences.sharePaths = paths
            state.refresh()
        }
    }

    private func refreshCertificate() {
        do {
            try WebDAVCertificate.regenerate()
            state.refresh()
            if server.running { server.restart() }
            state.notice = "证书已刷新"
        } catch {
            state.notice = "证书刷新失败，再试一次"
        }
    }

    private func installCertificateOnMac() {
        WebDAVCertificate.installOnMac { error in
            if let error {
                state.notice = error
            } else {
                state.notice = "已信任，刷新 Safari 页面即可"
            }
        }
    }
}
