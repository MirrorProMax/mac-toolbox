import SwiftUI
import AppKit

/// 设置面板的本地状态。命令行 swiftc 下 @State 宏不可用，统一用 ObservableObject。
final class WebDAVSettingsState: ObservableObject {
    static let shared = WebDAVSettingsState()

    @Published var certSummary = ""
    @Published var rootPath = ""
    @Published var notice = ""

    private init() { refresh() }

    func refresh() {
        certSummary = WebDAVCertificate.summary()
        rootPath = WebDAVPreferences.rootURL.path
    }
}

struct WebDAVSettings: View {
    @AppStorage(WebDAVPreferences.enabledKey) private var enabled = WebDAVPreferences.enabledDefault
    @AppStorage(WebDAVPreferences.portKey) private var port = WebDAVPreferences.portDefault
    @AppStorage(WebDAVPreferences.usernameKey) private var username = WebDAVPreferences.usernameDefault
    @AppStorage(WebDAVPreferences.passwordKey) private var password = WebDAVPreferences.passwordDefault

    @ObservedObject private var server = WebDAVServer.shared
    @ObservedObject private var state = WebDAVSettingsState.shared

    private let portFormatter = integerFormatter(min: 1, max: 65535)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("服务") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("启用 WebDAV 服务（HTTPS）", isOn: $enabled)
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
                    HStack {
                        Text("连接地址")
                        Spacer()
                        Text(server.serverURL)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Button("复制") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(server.serverURL, forType: .string)
                        }
                    }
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
                    Text("客户端看到的根目录就是这个文件夹。默认使用「下载」文件夹。")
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
                    Text("刷新会用当前所有网卡地址重新签发自签证书（含 VPN 地址）。证书只在本机，不入库；私钥从不导出。")
                        .font(.caption).foregroundStyle(.secondary)
                    if !state.notice.isEmpty {
                        Text(state.notice).font(.caption).foregroundStyle(.green)
                    }
                }
                .padding(8)
            }

            Text("注意：Apple「文件」App 不支持 WebDAV，无法直接连本服务。请用支持 WebDAV 的第三方 App（FileBrowser、Documents、FE 文件精灵等）连接；自签证书需在客户端确认信任。")
                .font(.caption).foregroundStyle(.orange)

            Spacer()
        }
        .onAppear { state.refresh() }
    }

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = WebDAVPreferences.rootURL
        panel.begin { reply in
            guard reply == .OK, let url = panel.url else { return }
            WebDAVPreferences.rootURL = url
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
