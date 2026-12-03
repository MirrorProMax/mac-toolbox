# AGENT.md — #05 Safari 图片保存模块

本文件是 `Modules/SafariImageSaver/` 的模块级协作约定。**本工程的 Safari 扩展随工具箱 App 一起构建并内嵌，不存在独立容器 App。** 改动前先读完第 1 节与第 5 节签名约定。

## 1. 身份与编译边界

- `manifest.json`：`code = "08"`、`name = "Safari 图片保存"`、`symbol = "puzzlepiece.extension"`、`kind = "feature"`、`moduleClass = "SafariModule"`。
  - 注意 manifest 的 `summary` 仍是历史文案「需单独构建启用」，**与实际不符**；以 `SafariModule.swift` 的 `summary`「已随工具箱内置，去 Safari 启用即可」为准。
- `manifest.json` 的 `sources` 只有 `SafariModule.swift`（模块类 + 引导 spec）。**扩展的 Swift/JS 不进 manifest**，由根 `build.sh` 单独编译/拷贝（见第 4 节）。
- 模块类 `SafariModule`：`capabilities = [.browserExtension]`，`browserExtensionSpec` 显式标注可选类型（`: BrowserExtensionSpec?`），否则静默落默认 `nil`、引导面板消失且无编译错误。
  - 宿主 `ToolboxSettingsView` 按 `.browserExtension` 取模块，`BrowserExtensionPane` 渲染 `detail`、编号 `steps`、`embeddedPath`（路径仅展示，不参与加载逻辑）。**模块自己不写界面、不进普通设置面板**。

## 2. 引导步骤（`SafariModule.swift`，文案与 README 一致）

1. Safari › 设置 › 高级 › 勾选「显示网页开发者功能」。
2. Safari › 设置 › 开发者 › 勾选「允许未签名扩展」（**退出 Safari 会重置，每次重开都要重勾**）。
3. Safari › 设置 › 扩展 › 勾选「SafariExtension」。
4. 按住 Option 单击网页图片即可保存（弹出位置选择）。
- `embeddedPath`：`Mac 工具箱.app/Contents/PlugIns/SafariExtension.appex`。

## 3. 扩展工程（`OptionClickSaver/`）

源码目录只有两个 Swift 文件 + 一组 Web 资源（无 Xcode 工程文件）：

| 文件 | 作用 |
| --- | --- |
| `OptionClickSaver/AppSettings.swift` | `SaveDestination`（`.downloads`/`.photos`）；`destinationKey`；`extensionBundleID`；`appGroupID = group.com.optionclicksaver.app`。双存储：App Group（`UserDefaults(suiteName:)`，用户级、重装保留）为主，本地 `.standard` 兜底并迁移旧值；`groupAvailable` 用写探针实测可写性，回传 popup 显示「用户级（重装保留）/扩展本地（重装丢失）」。`destination.set` 同时写两处。 |
| `SafariExtension/SafariWebExtensionHandler.swift` | `@objc(SafariWebExtensionHandler)` + `NSExtensionRequestHandling`。`beginRequest` 从 `SFExtensionMessageKey` 取消息，分派：`getSettings`/`setSettings`（写后回读校验）/`requestPhotoAccess`/`openPhotosSettings`/`openSafariPreferences`/`openSettings`/`saveImage`。 |
| `SafariExtension/SafariExtension.entitlements` | app-sandbox、application-groups、downloads.read-write、network.client、photos-library。**不含** `com.apple.developer.web-extension`。 |
| `SafariExtension/Info.plist` | `NSExtensionPointIdentifier = com.apple.Safari.web-extension`、`NSExtensionPrincipalClass = SafariWebExtensionHandler`、`NSPhotoLibraryAddUsageDescription`。bundle id 由 build.sh sed 为 `com.example.mactoolbox.app.extension`。 |
| `Resources/manifest.json` | MV3；权限 `nativeMessaging`/`storage`，`host_permissions: <all_urls>`；`background.service_worker = background.js`；content script 全 URL、`document_start`、`all_frames`；`action.default_popup = popup.html`。 |
| `Resources/content.js` | 只在 `event.altKey && button===0`（macOS Option）时触发；沿事件目标向上找 `<img>`（`currentSrc`/srcset）或 `<svg><image>`，兜底叶子节点 `background-image`（排除 `data:image/svg+xml`）；`blob:` fetch→FileReader 转 data URL；`data:` 超 18MB 拒绝；发 `{type:'saveImage', url, referer, filenameHint}`；页面底部 toast 显示结果。20s 超时。 |
| `Resources/background.js` | `NATIVE_APP_ID = 'com.optionclicksaver.app'` 仅为占位（Safari 忽略该参数，消息由 Safari 路由到内嵌扩展 handler）；白名单转发 Web 消息到 `browser.runtime.sendNativeMessage`，25s 超时；`saveImage` 结果写 `browser.storage.local.lastSave` 供 popup 显示。 |
| `Resources/popup.html` / `popup.js` | 默认保存位置二选一（下载文件夹/照片 App）；照片权限状态与授权/系统设置按钮；显示「上次保存」「配置存储」；所有操作经 background 转发（15s 超时）。 |

**关于「保存路径」**：JS 侧**从不传文件系统路径**。`saveImage` 消息只带图片 URL、referer、文件名提示；保存目录由原生端决定（下载走 `.downloadsDirectory`，照片走 PhotoKit），目标从 App Group 共享设置读取。

## 4. 保存流程（`SafariWebExtensionHandler.swift`）

- `handleSaveImage`：取 `url`（必填）/`referer`/`filenameHint` → `fetchImageData`：`data:` URL base64 解码并解析 MIME；仅 http/https；30s 超时、带 `Referer` 与 Safari UA；非 2xx 报「服务器返回 HTTP xxx，可能是防盗链限制」；**单张上限 60MB**。
- `imageExtension`：按魔数识别 jpg/png/gif/webp/bmp/heic，退 MIME，退路径扩展名，兜底 `img`。
- `sanitizedBase`：路径末段、剔除非法字符、截断 80 字符、空值用时间戳。
- `.downloads` → `saveToDownloads`：`FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first`（下载文件夹根目录，不另建子目录）；同名冲突追加 `-2/-3`；`.atomic` 写。
- `.photos` → `saveToPhotos`：临时文件 + `PHAssetChangeRequest.creationRequestForAssetFromImage`。
- 支持范围：`<img>`（含 srcset）、`<svg><image>`、`background-image`、`blob:`/`data:`；JPEG/PNG/GIF/WebP/BMP/HEIC/TIFF/SVG。
- 扩展进程弹照片权限框可能不生效，需去系统设置 › 隐私与安全性 › 照片手动允许。

## 5. 构建与签名（改动前必读）

- 触发条件：`build.sh` 在 `--modules all` 或参数含 `08` 时（`case ",$MODULES_ARG," in *,07,*)`）设 `INCLUDES_SAFARI=1`；不含 07 时完全不内嵌。
- appex 编译：`swiftc -O -target <arch>-apple-macosx13.0`（容器是 14.0）-framework Foundation/AppKit/SafariServices/Photos `-Xlinker -e _NSExtensionMain`，只编 `AppSettings.swift` + `SafariWebExtensionHandler.swift`；产物放 `Contents/PlugIns/SafariExtension.appex/`，资源直接 cp `Resources/*`，Info.plist sed 替换 bundle id。
- **签名分层**：扩展固定 ad-hoc（`codesign -s - --entitlements SafariExtension.entitlements`，Safari「允许未签名扩展」识别的就是 ad-hoc）；容器用固定自签名 `MacToolbox Local Signing`（或 `SIGN_IDENTITY`）+ `App/Toolbox.entitlements`。**禁止 `codesign --deep`**（会覆盖扩展的 sandbox/group 权限）。
- **容器绝对不能带 `com.apple.developer.web-extension` entitlement**——受限 entitlement，自签名带上会被系统拒绝启动（Launch failed 163）。本地开发靠 Safari 开发者设置「允许未签名扩展」，无需 Apple 开发者账号。容器 entitlements 只有 application-groups。
- `OptionClickSaver/dist/OptionClickSaver.app/` 是旧独立 App 的构建残留（已 git 忽略），当前 build.sh 不生成也不清理；从旧方案升级的用户应删除 `/Applications/OptionClickSaver.app` 避免两个容器/同名扩展冲突。
- 已知现状风险：`SafariWebExtensionHandler.openContainerApp()` 用 `optionclicksaver://settings`，但当前容器 `App/Info.plist` 没有 `CFBundleURLTypes`，该 scheme 只注册在旧独立 App 里——弹窗「在 Safari 中启用扩展…」可能打不开预期界面。修复需在容器 Info.plist 注册 scheme，而不是恢复独立 App。

## 6. 验证与排障

- 验证：`./build.sh --modules 08`（纯容器 App）、`--modules all` 0 error/0 warning；运行后确认 `Contents/PlugIns/SafariExtension.appex` 存在、Safari 按第 2 节启用后 Option+点击图片保存到下载文件夹/照片、弹窗切换目标生效、同名不覆盖。
- 排障：扩展列表看不到 → 没勾「允许未签名扩展」（退出 Safari 会重置）；「原生端没有响应/超时」→ 扩展未启用或未勾允许未签名（content 20s / background 25s / popup 15s 三处超时）；HTTP 403 → 站点防盗链，右键另存。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
