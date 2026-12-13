import SwiftUI
import AppKit

/// 设置面板的本地状态。命令行 swiftc 下 @State 宏不可用，统一用 ObservableObject。
final class WebFileSettingsState: ObservableObject {
    static let shared = WebFileSettingsState()

    @Published var certSummary = ""
    @Published var rootPath = ""
    @Published var token = ""
    @Published var notice = ""

    private init() { refresh() }

    func refresh() {
        certSummary = WebDAVCertificate.summary()
        rootPath = WebFilePreferences.rootURL.path
        token = WebFilePreferences.accessToken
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
                    HStack {
                        Text("访问令牌")
                        Spacer()
                        TextField("令牌", text: $state.token)
                            .textFieldStyle(.roundedBorder).frame(width: 260)
                            .font(.system(.caption, design: .monospaced))
                            .onChange(of: state.token) { _, newValue in
                                WebFilePreferences.accessToken = newValue
                            }
                        Button("重新生成") {
                            state.token = WebFilePreferences.regenerateToken()
                        }
                    }
                    Text("用 iPhone Safari 打开上面的地址 → 输入下面账号密码（可让钥匙串记住）→ 浏览、下载、上传、删除、新建文件夹。令牌在网址里，等于第二重密钥，别发到群里。")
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

            GroupBox("共享目录") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(state.rootPath)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Spacer()
                        Button("选择…") { chooseRoot() }
                    }
                    Text("浏览器里看到的根目录就是这个文件夹。默认使用「下载」文件夹。")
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

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = WebFilePreferences.rootURL
        panel.begin { reply in
            guard reply == .OK, let url = panel.url else { return }
            WebFilePreferences.rootURL = url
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
