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
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("服务") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("启用网页文件服务（HTTPS）", isOn: $enabled)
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
                              help: "1~65535，默认 49152。修改后若服务正在运行会自动重启。")
                        .onChange(of: port) { _, _ in
                            if server.running { server.restart() }
                        }
                }
                .padding(8)
            }

            GroupBox("Safari 访问地址") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(server.serverURL)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("复制") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(server.serverURL, forType: .string)
                        }
                    }
                    Text("用 iPhone Safari 打开上面的地址 → 输入下面账号密码（可让钥匙串记住）→ 选择共享文件夹 → 浏览、下载、上传、删除、新建文件夹。全程 HTTPS，账号密码和文件内容都加密。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
            }

            GroupBox("账号（手动配置，不使用 Mac 登录密码）") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("用户名")
                        Spacer()
                        TextField("例如 davtest", text: $username)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                            .onChange(of: username) { _, _ in if server.running { server.restart() } }
                    }
                    HStack {
                        Text("密码")
                        Spacer()
                        SecureField("自行设置", text: $password)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                            .onChange(of: password) { _, _ in if server.running { server.restart() } }
                    }
                }
                .padding(8)
            }

            GroupBox("共享目录（可添加多个）") {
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
                    Text("浏览器根页面会列出这些文件夹，点进去即可浏览。默认使用「下载」文件夹；全部移除后自动回落到下载。同名文件夹会自动加 -2、-3 区分。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
            }

            GroupBox("证书") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(state.certSummary)
                        .font(.caption)
                        .textSelection(.enabled)
                    HStack {
                        Button("手动刷新证书") { refreshCertificate() }
                        Button("导出到本机…") { WebDAVCertificate.export() }
                        Button("隔空投送到 iPhone") { WebDAVCertificate.airdrop() }
                    }
                    Text("刷新会用当前所有网卡地址重新签发自签证书（含 VPN 地址）。证书只在本机，不入库；私钥从不导出。Safari 首次打开需安装证书并开启完全信任。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !state.notice.isEmpty {
                        Text(state.notice).font(.caption).foregroundStyle(.green)
                    }
                }
                .padding(8)
            }

            Spacer()
        }
        .onAppear { state.refresh() }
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
            state.notice = "刷新失败：\(error.localizedDescription)"
        }
    }
}
