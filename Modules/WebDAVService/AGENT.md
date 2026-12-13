# AGENT.md — 网页文件服务模块（#08）

目录名仍叫 `WebDAVService`，但功能已于 2026-12-13 从 WebDAV 改为「HTTPS 网页文件服务」。保留目录名是为了不破坏仓库结构与历史；源码类名、manifest 名称都已改。

## 身份与能力

- `manifest.json`：`code = "08"`、`kind = "feature"`、`moduleClass = "WebFileModule"`。
- 能力：`.menu` + `.settings` + `.lifecycle`。生命周期负责 App 启动时按偏好开关拉起服务、退出时停止。
- 设置面板只有一页，不做子功能编号。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| `WebFilePreferences.swift` | 模块私有 UserDefaults 键。**Swift 标识符改名，但落盘键保留 `webdav*`**：`webdavEnabled` / `webdavPort` / `webdavUsername` / `webdavPassword` / `webdavRootPath` / `webdavP12Passphrase`，另加 `webdavAccessToken` |
| `WebDAVCertificate.swift` | 调用 `/usr/bin/openssl` 生成 / 刷新自签证书，导出证书、触发隔空投送、取本机 IPv4 写进 SAN。文件名保留历史命名 |
| `WebFileServer.swift` | `NWListener` + TLS 的 HTTPS 服务；Basic Auth + URL 令牌；目录 HTML、GET/HEAD、PUT 上传、DELETE、MKCOL |
| `WebFileSettings.swift` | 设置面板；本地状态用 `ObservableObject`，命令行 swiftc 下不能用 `@State` |
| `WebFileModule.swift` | 模块类、菜单项（开关 + 复制 Safari 地址）、生命周期 |

## 关键约定

- 账号密码是用户手动配置，**不接 OpenDirectory、不用 Mac 登录密码**。
- 访问令牌在 URL 路径第一段：`https://IP:端口/<令牌>/`。令牌不对直接 403，不先做 Basic Auth，避免泄露认证信息。令牌 + 账号密码是双因素，不要退化成单一口令。
- 所有路径都要过 `WebFileServer.resolve(_:)`：去掉令牌段后拼到共享目录，解析符号链接后仍必须在目录内，不可放开目录穿越。
- 下载走 `FileHandle` 分块流式发送，并支持单段 `Range` 续传；不要把整个文件读进内存。
- P12 口令随机生成后只存本机 UserDefaults；私钥与 P12 只写 Application Support，只导出证书，不入库。
- 依赖 `Network` + `Security`，已在根 `build.sh` 声明。

## 已知边界

- Apple「文件」App 的内置「连接服务器」只走 SMB，WebDAV / FTP / AFP 不在其中，不要为它改回 WebDAV 服务；想用文件 App 就走系统 SMB 共享，与本模块无关。
- Safari 是浏览器不是文件管理器：不适合在目录间拖拽、原地编辑回写、后台传输。本模块定位是「取文件 / 放文件」。
