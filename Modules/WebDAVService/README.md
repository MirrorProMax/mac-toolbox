# #08 WebDAV 服务

在本机启动 HTTPS WebDAV 服务，供支持 WebDAV 的客户端在局域网或 VPN 内访问指定文件夹。

## 功能

- 菜单 / 设置均可开关服务，端口默认 49152。
- 账号密码在设置里手动配置，不使用 Mac 登录账号或登录密码。
- 共享目录默认「下载」文件夹，可用 NSOpenPanel 改到任意本机目录。
- HTTPS 使用本机生成的自签证书，SAN 包含当前所有网卡 IPv4 地址。
- 设置里可手动刷新证书、导出证书到指定位置、触发隔空投送把证书发到 iPhone。
- 导出只包含证书，私钥与 P12 只留在本机 Application Support，不入库、不上传。

## 客户端说明

Apple「文件」App 不支持 WebDAV，无法直接连接本服务。请使用支持 WebDAV 的第三方 App（FileBrowser、Documents、FE 文件精灵等）。自签证书需要在客户端确认信任或安装后开启完全信任。

## 构建

由根目录 `build.sh` 按 manifest 收集源码，无独立构建脚本。依赖 Network 与 Security 框架，均在根构建脚本中声明。
