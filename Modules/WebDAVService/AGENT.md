# AGENT.md — WebDAV 服务模块（#08）

## 身份与能力

- `manifest.json`：`code = "08"`、`kind = "feature"`、`moduleClass = "WebDAVModule"`。
- 能力：`.menu` + `.settings` + `.lifecycle`。生命周期负责 App 启动时按偏好开关拉起服务、退出时停止。
- 设置面板只有一页，不做子功能编号。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| `WebDAVPreferences.swift` | 模块私有 UserDefaults 键：开关、端口、账号、密码、共享目录、P12 口令 |
| `WebDAVCertificate.swift` | 调用 `/usr/bin/openssl` 生成 / 刷新自签证书，导出证书、触发隔空投送、取本机 IPv4 写进 SAN |
| `WebDAVServer.swift` | `NWListener` + `NWProtocolTLS.Options` 的 HTTPS 服务；Basic Auth；WebDAV 方法解析 |
| `WebDAVSettings.swift` | 设置面板；本地状态用 `ObservableObject`，命令行 swiftc 下不能用 `@State` |
| `WebDAVModule.swift` | 模块类、菜单项（开关 + 复制地址）、生命周期 |

## 关键约定

- 账号密码是用户手动配置（`webdavUsername` / `webdavPassword`），**不接 OpenDirectory、不用 Mac 登录密码**。把它接回系统账号属于回退。
- 证书每次刷新都用当前所有网卡地址重签 SAN（含 VPN 地址）；P12 口令随机生成后只存本机 UserDefaults，源码里不得写死。
- 私钥与 P12 只写 `~/Library/Application Support/MacToolbox/WebDAV/`，只导出 `cert.pem`，禁止把证书内容写进仓库。
- `WebDAVServer.resolve(_:)` 必须把路径限制在共享目录内（含符号链接解析），不可为了「方便」放开目录穿越。
- 依赖 `Network` + `Security` 框架，已在根 `build.sh` 的 FRAMEWORKS 中声明。

## 已知边界

- Apple「文件」App 不支持 WebDAV（输入 `https://` 会报「URL 不受支持」，输入裸地址会走 SMB 认证），不要为此改服务协议；客户端改用支持 WebDAV 的第三方 App。
- 服务只绑定 TCP，端口冲突时状态栏消息会显示原因；不要在代码里自动换端口。
