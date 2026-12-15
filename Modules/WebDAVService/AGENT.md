# AGENT.md — 网页文件服务模块（#08）

目录名仍叫 `WebDAVService`，但功能已于 2026-12-13 从 WebDAV 改为「HTTPS 网页文件服务」。保留目录名是为了不破坏仓库结构与历史；源码类名、manifest 名称都已改。

## 身份与能力

- `manifest.json`：`code = "08"`、`kind = "feature"`、`moduleClass = "WebFileModule"`。
- 能力：`.menu` + `.settings` + `.lifecycle`。生命周期负责 App 启动时按偏好开关拉起服务、退出时停止。
- 设置面板只有一页，不做子功能编号。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| `WebFilePreferences.swift` | 模块私有 UserDefaults 键。**Swift 标识符改名，但落盘键保留 `webdav*`**：`webdavEnabled` / `webdavPort` / `webdavUsername` / `webdavPassword` / `webdavRootPath`（历史单目录，仅迁移用）/ `webdavSharePaths`（多目录）/ `webdavP12Passphrase` / `webdavAccessToken`（历史令牌键，已停用但保留不删） |
| `WebDAVCertificate.swift` | 用 `/usr/bin/openssl` 生成 / 刷新「根证书 + 站点证书」两层链，导出 / 隔空投送根证书，取本机 IPv4 写进站点证书 SAN。文件名保留历史命名 |
| `WebFileServer.swift` | `NWListener` + TLS 的 HTTPS 服务；Basic Auth；原始目录页 + `/web/` 页面路由 + `/web/api/list/…` 目录 JSON + `/web/api/thumb/…` 缩略图、GET/HEAD、PUT 上传、DELETE（移到废纸篓）、MKCOL、Range 流式读取与 MIME |
| `WebThumbnail.swift` | 用 QuickLookThumbnailing 生成图片 / 视频 / PDF 的 PNG 缩略图，`NSCache` 按路径 + 修改时间 + 大小缓存；单次最多等 8 秒，失败返回 nil 让前端回退类型图标 |
| `WebBrowserPage.swift` | `/web/` 网页文件浏览器的页面外壳：内嵌 JSON 的单页，图标 / 列表 / 分栏三种视图 + 面包屑 + 筛选 + 名称/大小/日期排序，三种视图都有缩略图和选中态，方向键导航、Enter 打开、退格返回上级，视频 / 音频 / 图片 / PDF 内联打开；不改动历史目录页 |
| `WebFileSettings.swift` | 设置面板；可添加 / 移除多个共享目录；本地状态用 `ObservableObject`，命令行 swiftc 下不能用 `@State` |
| `WebFileModule.swift` | 模块类、菜单项（开关 + 复制 Safari 地址）、生命周期 |

## 关键约定

- 账号密码是用户手动配置，**不接 OpenDirectory、不用 Mac 登录密码**。
- **2026-12-14 起不再有 URL 令牌**：访问地址就是 `https://IP:端口/`。安全 = HTTPS 自签证书 + Basic Auth 账号密码。历史 `webdavAccessToken` 键停用但保留（键名不动，禁止复用为其他用途，否则会读到旧值）。别把端口映射到公网；密码强度是最后一道门。
- 共享目录：`WebFilePreferences.sharePaths` 存数组，旧 `webdavRootPath` 只在新键无值时迁移一次；`shares` 用目录名当网址第一段，重名加 `-2`/`-3`。根页 `/` 列共享名（`shareName == nil`），无共享名时只用于展示，不做文件操作。
- 所有路径都要过 `WebFileServer.resolve(_:)`：第一段必须匹配某个共享名，再拼相对路径、解析符号链接后仍必须在目录内，不可放开目录穿越；禁止写入 / 移除共享根目录本身。
- **删除硬约束（2026-12-14）**：删除一律 `FileManager.trashItem(at:resultingItemURL:)` 移到废纸篓，**严禁用 `removeItem` 永久删除、也不要回退**。接口抛错或原文件仍在都按失败返回 500，绝不退化成直接删除。这是服务端约束，绕过网页直接发 `DELETE` 也只能进废纸篓。前端按钮文案「移到废纸篓」，点击先 `confirm()` 二次确认，取消则不发请求。
- 下载走 `FileHandle` 分块流式发送，并支持单段 `Range` 续传；不要把整个文件读进内存。
- P12 口令随机生成后只存本机 UserDefaults；私钥 / CA 私钥 / P12 只写 Application Support，不入库。导出的只有根证书 `cert.pem`；`server.pem` 是站点证书，`identity.p12` 只是本机备份兼容。
- 依赖 `Network` + `Security` + `QuickLookThumbnailing`，已在根 `build.sh` 声明。
- **两个地址（2026-12-14）**：`/` 是原始文件入口，历史行为不动，留给其他 App 按路径取文件；`/web/` 是网页文件浏览器，卡片视图 / 面包屑 / 筛选，媒体点开用 `<video>` / `<audio>` / `<img>` / `<iframe>` 内联播放。两者共用同一端口、同一 Basic Auth。`WebFileServer.browserURL` 生成浏览器地址，设置页与菜单分别提供复制入口。
- `/web` 是保留路径：共享文件夹不要命名为 `web`，否则页面路由会盖住该共享。媒体卡片仍指向原始路径 `/<共享名>/…`，所以浏览器和 Old API 走同一条 GET 通道；`sendFile` 必须按扩展名给正确 `Content-Type`，否则 Safari 会下载而不是播放。Range 读取要严格遵守 `Content-Range` 的 end，别把剩余文件全发完。
- 三种视图（2026-12-14）：页面右上角切图标 / 列表 / 分栏，选择存 localStorage。图标 / 列表用首屏内嵌 JSON；分栏按需调 `/web/api/list/<共享名>/<子路径>/` 取同结构 JSON，逐层展开，最右栏预览媒体。目录数据在 `webRootData()` / `webDirectoryData()` 里生成，页面与 API 共用，别再各拼一份。Swift 多行字符串里 JS 正则的 `\/` 会被当转义报错，用 `startsWith`/`endsWith` 代替。
- 键盘与选中（2026-12-14）：`focus = {col, row}` 是唯一真相源，col = -1 表示当前页（图标 / 列表），col ≥ 0 表示分栏第几列；退格回上级。
  - **分栏按访达行为（2026-12-14 重做）**：选中文件夹就立即在右栏加载其内容（鼠标点击与 `↑/↓` 都走 `focusEntry()`），**不**需要按 `→` 或 Enter；`→` 只把焦点移进已展开的右栏（`stepColumn()`），`←` 回父列，Enter 只打开文件。焦点始终留在被选中的文件夹上，不因展开而跳列。参考访达官方规则 "Clicking on a folder displays its contents in the column to the right"。
  - 分栏行只显示类型 emoji，**不显示缩略图**（用户明确要求）；缩略图只在图标 / 列表视图和预览列出现。
  - 列标题存 `column.title`，**不能**用 `DATA.crumbs[index]`——展开中间列的子文件夹后全局面包屑会变，按索引取标题会错位。
  - `navSeq` 自增序号防止快速连按 `↑/↓` 时旧的异步目录响应覆盖新列；响应回来先比对序号再改 `columns`。
  - 分栏进子目录要同步 `DATA.entries = payload.entries`，否则切回图标 / 列表会显示旧目录。`bindRows` 必须按 `data-col` 限定选择器，否则分栏所有行的点击都绑到最后一列。
- 隐藏项（2026-12-14）：浏览器页面的 `visible()` 统一过滤 `.` / `$` 前缀的条目，三种视图与分栏每列都走这一处；服务端 JSON 和老地址 `/` 照常返回，其他 App 按路径取文件不受影响。页面工具条有「显示隐藏项」复选框，状态存 `webhidden`，切换时重置 `focus.row` 再重渲染，避免焦点落到被隐藏的行上。
- 视频预览与播放尺寸（2026-12-15）：分栏预览列的视频只放 `<video>`，**不要**再叠 `thumbHTML` 或 `poster`（否则多出一张封面图）；预览列加 `.preview` 类 `flex:1 1 320px;max-width:none` 吃掉桌面右侧空白，媒体宽 100% / 高上限 62vh。全屏播放器给 video 显式 `width:100%`（浏览器不会自动放大 intrinsic 尺寸小的视频），桌面高度 `calc(100vh - 96px)`；`@media (max-width:767px)` 下 padding 归零、video 正好 100vw × 100vh，caption 固定到底部，避免手机上看不全。
- 排序方向（2026-12-15）：默认方向按列定——`defaultAsc = key => key !== 'sizeValue'`，即大小默认倒序、名称和日期默认顺序。工具条有 `#sortdir` 按钮显示「顺序 ↑ / 倒序 ↓」，点击走 `toggleDirection()` 翻转并存 `websortasc`。切换排序列（`setSort`）时套用该列默认值，只有点同一列表头或方向按钮才翻转——不要再让切列一律 `sortAsc = true`，否则大小排序一进去是顺序。
- **父列数据快照（2026-12-15）**：`initColumns()` 里当前目录那一列不能写 `data: DATA` 共用引用——`focusEntry()` 展开子目录会执行 `DATA.entries = payload.entries`，共享引用会让父列内容一起变成子目录的内容（用户现象：「选中某个文件夹，父级文件夹也跟着变」）。改成 `Object.assign({}, DATA, {crumbs: DATA.crumbs.slice(), entries: DATA.entries.slice()})` 做快照，数组也要复制；其他列的 `data` 来自 `loadPath()` 的 JSON，本来就是独立对象。别改回直接引用。

- 分栏列宽（2026-12-15）：`.col` 去掉固定 230pt，`renderColumns` 里用离屏 canvas `measureText` 按每列实际文件名测宽，取**第二长**的名字加 54pt（图标 18 + 间距 + 内边距）定列宽，clamp 到 160–420pt。这样第一长的名字必然换行，其余完整显示，正是用户要的效果。`.crow` 去掉 `white-space:nowrap`、`.cname` 用 `overflow-wrap:anywhere` 才换得行；预览列 `.col.preview` 不受影响，仍弹性占满右侧。
- 设置页滚动（2026-12-15）：宿主的 `detailPane` 没有 ScrollView，模块内容一长就被截断。`WebFileSettings.body` 自己用 `ScrollView(.vertical)` 包住整个 VStack，删掉末尾 `Spacer()`（在滚动容器里没有意义），内层 `.frame(maxWidth: .infinity, alignment: .leading)`、外层铺满再 `.onAppear`。不要改宿主 `App/`。
- 缩略图（2026-12-14）：`/web/api/thumb/<共享名>/<文件路径>` 输出 PNG，前端三种视图的 `<img>` 都带 `onerror="this.remove()"`，QuickLook 不支持的类型（如 `desktop.ini`）自然回退到 emoji 类型图标。Swift 多行字符串里 JS 的 `\'` 会被吃掉导致语法错误，属性里别用转义单引号。
- **TLS 身份不能用 `SecPKCS12Import`（2026-12-14）**：那条路拿到的私钥由 securityd 代签，TLS 1.3 握手卡在 `SecKeyCreateSignature → mach_msg`，表现为 TCP 已连上但浏览器一直转圈。现在 `WebDAVCertificate.identity()` 用 openssl 把 PEM 转成 DER，`SecKeyCreateWithData` 生成本地 SecKey + `SecIdentityCreate` 组身份，签名在进程内完成。诊断手法：`sample <PID> 1` 看是否停在 `ssl_private_key_sign_callback`。
- **两层证书（2026-12-15，iOS 打不开的根因）**：旧版一张自签证书同时是根和站点（`CA:TRUE`）。Apple 的 `SecTrustOptionFlags.leafIsCA` 明确表示默认不允许 CA 证书当叶证书，Safari 不开这个开关 → iOS 先报「不安全」，点继续后握手直接断；FE 文件管理器走系统信任库，症状相同。修法是 `regenerate()` 生成 `cert.pem`（根，`CA:TRUE`，3650 天）+ `server.pem`（站点，`CA:FALSE`，397 天，SAN 含当前本机 IP，EKU serverAuth，由根签发）；TLS 身份用 `server.pem` + `key.pem`，握手只发叶证书，客户端凭已信任的根补全链。手机只装 `cert.pem` 并在「证书信任设置」开启完全信任；换证书后旧根必须重装。验证：`openssl verify -CAfile cert.pem server.pem` 通过，`openssl s_client -CAfile cert.pem` 显示 depth=1/0 都 verify return:1。用户添加的 CA 不受 Apple 398 天限制，但站点证书仍按 397 天签发。

- **本机一键信任（2026-12-15）**：设置页证书区的「添加到 Mac」把 `cert.pem` 装进当前用户的 `login.keychain-db` 并 `security add-trusted-cert -r trustRoot`，不用 sudo / AppleScript 提权（与 `scripts/setup-signing.sh` 同一模式），但系统仍会弹一次信任设置授权框——这是 macOS 硬性要求，绕不过，文案要说「弹出授权时点允许」。因此 `security` 调用必须放 `DispatchQueue.global`，主线程同步等会在授权期间卡死设置界面。只装根证书、不导入私钥。重签过证书后同名旧根仍在钥匙串里，先 `delete-certificate -c <CA CN>`（返回码忽略）再 add，保证幂等且只有当前根被信任。成功提示「已信任，刷新 Safari 页面即可」。不要改走系统钥匙串 / AppleScript 提权：那会弹管理员密码框，更麻烦。

- **默认端口 49160（2026-12-15）**：旧默认 49152 是 IANA 动态端口起点，被 `rapportd`（隔空投送）与 `remotepaid`（远程管理）以 IPv6 链路本地地址的 ESTABLISHED 连接长期占用。`lsof -iTCP:49152 -sTCP:LISTEN` 查不到（是 ESTABLISHED 不是 LISTEN），但 `NWListener` 绑 `.ipv4(.any):49152` 会 `failed POSIX 48 Address already in use`，表现是「进程活着、开关开着、证书正常，但端口没监听、curl code=000」。诊断手法：在 `start()` 里把每个分支和 `stateUpdateHandler` 写到临时文件，重建后直接读——`log show` 在本机被 zsh 插件报错干扰抓不到。换 49160 立刻 `ready`。**端口只影响地址，不进证书 SAN**，改端口不用重签证书，但手机书签要跟着改。

## 已知边界

- Apple「文件」App 的内置「连接服务器」只走 SMB，WebDAV / FTP / AFP 不在其中，不要为它改回 WebDAV 服务；想用文件 App 就走系统 SMB 共享，与本模块无关。
- Safari 是浏览器不是文件管理器：不适合在目录间拖拽、原地编辑回写、后台传输。本模块定位是「取文件 / 放文件」。
- 加密边界：HTTPS 保护内容（账号密码、路径、文件字节），不保护元数据（通信 IP / 端口 / 流量大小 / 时间）。同网段设备仍能看到元数据，但看不到内容与明文密码。自签证书私钥只在本机；若手机装了攻击者的根证书，TLS 可能被中间人。
