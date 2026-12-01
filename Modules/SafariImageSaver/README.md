# Option Click Saver — Safari 一键保存图片扩展

在 Safari 中**按住 `Option` 点击任意图片**，图片会自动保存到：

- **下载文件夹**（默认）— 直接平铺保存到 `~/Downloads`，不建子目录；同名文件自动加 `-2`、`-3` 后缀
- **照片 App** — 通过 PhotoKit 写入系统「照片」图库

默认位置在 **Safari 工具栏的扩展弹窗**中切换（点扩展图标即可设置）。容器 App 只负责提醒用户在 Safari 中启用扩展，不再承载任何设置。

**配置是用户级的**：设置写入 App Group 容器 `~/Library/Group Containers/group.com.optionclicksaver.app/`，重装或更新 App 后自动保留，不需要重新选一遍。弹窗「状态」区会显示当前是「用户级（重装保留）」还是「扩展本地（重装丢失）」。从旧版本升级时，会自动把原先存在扩展沙盒里的设置迁移到用户级。

---

## 为什么需要原生 App

Safari **不支持 `browser.downloads` API**（MDN 兼容性表标记为 No support），纯 Web 扩展无法把文件写入下载文件夹，更无法写入照片图库。因此本项目采用 Apple 官方架构：

```
网页中的 <img>  --Option+Click-->  content.js  --runtime.sendMessage-->  background.js
        --sendNativeMessage-->  Safari 原生扩展 (SafariWebExtensionHandler)
        --URLSession 下载-->  写入 ~/Downloads 或 PHPhotoLibrary
```

- `content.js`：捕获阶段拦截 `altKey` 点击，取 `currentSrc`，处理 `blob:` / `data:` URL，阻止页面默认跳转
- `background.js`：WebExtension 不允许内容脚本直接给原生发消息，由此转发
- `SafariWebExtensionHandler.swift`：下载图片、校验格式、写文件 / 写照片图库，并把结果回传给页面提示

## 构建与安装

### 推荐：不需要 Xcode

本机只需 **Command Line Tools**（已具备），直接用 `swiftc` 编译并手工打包：

```bash
cd Modules/SafariImageSaver/OptionClickSaver
bash build_without_xcode.sh
```

产物：`OptionClickSaver/dist/OptionClickSaver.app`，脚本会自动打开。
`NO_OPEN=1 bash build_without_xcode.sh` 可以只构建不打开。

脚本做了：编译 App 与扩展 → 组装 `.app` / `.appex` bundle → 替换 Info.plist 变量 → 拷贝 Web 资源 → ad-hoc 签名（等同于 Xcode 的 Sign to Run Locally）→ 验签。

> 关键点：必须给 `swiftc` 传 `-target $(uname -m)-apple-macosx13.0`。不传的话默认最低系统版本是 28，在 macOS 27 上会报 `-10825` 无法启动。
> 如果系统里同时存在 Xcode 但尚未接受许可协议，`xcrun` 会拦截编译；脚本已改为直接调用 Command Line Tools 下的 `swiftc` 并显式指定 SDK，不受影响。

### 可选：用 Xcode 构建

如果已安装完整 Xcode，也可以直接用工程文件：

```bash
bash build.sh
```

或用 Xcode 打开 `OptionClickSaver.xcodeproj`，选 scheme `OptionClickSaver`，签名设为 **Sign to Run Locally**，`Cmd+R` 运行。

首次启用扩展（Safari 17+ / 本机 27；入口在「设置」里，不是菜单栏「开发」）：

1. 把 `dist/OptionClickSaver.app` 拖到「应用程序」文件夹并**打开一次**，让系统注册内嵌扩展
2. Safari → 设置 → 高级 → 勾选 **显示 Web 开发者功能**
3. Safari → 设置 → 开发者 → 勾选 **允许未签名的扩展**
4. Safari → 设置 → 扩展 → 勾选 **Option Click Saver**
5. 如果列表里仍没有：完全退出 Safari 再打开，并**重新勾选第 3 步**（该开关在退出 Safari 时会自动重置）

> Safari 默认忽略未签名扩展，所以不勾选「允许未签名的扩展」时，扩展根本不会出现在扩展列表里。这是正常现象，不是构建失败。

## 使用

1. 点击 Safari 工具栏的 **Option Click Saver** 图标，弹出设置窗口
2. 选择默认保存位置：`下载文件夹` 或 `照片 App`
3. 选「照片 App」时会出现照片权限状态：可点「授权」；扩展进程弹权限框不一定成功，还可点「系统设置」兜底
4. 弹窗里还能看到上次保存结果，以及「在 Safari 中启用扩展…」快捷入口
5. 在任意网页按住 `Option` 点击图片，页面底部显示「✅ 已保存到…」
6. 打开容器 App 只会看到启用提醒，没有设置项

支持：`<img>`（含 `srcset` 自动选中的 `currentSrc`）、`<svg><image>`、叶子元素的 `background-image`、`blob:` 与 `data:` 图片。
图片格式识别：JPEG / PNG / GIF / WebP / BMP / HEIC / TIFF / SVG；单张上限 60 MB。

## 文件结构

```
OptionClickSaver/
├── OptionClickSaver.xcodeproj/       # 工程文件（App + App Extension 两个 target）
├── OptionClickSaver/                 # 容器 App：只提醒启用扩展
│   ├── OptionClickSaverApp.swift     # 处理 URL Scheme，跳到 Safari 扩展设置
│   ├── ContentView.swift             # 启用步骤提醒
│   ├── AppSettings.swift             # 两个 target 共用
│   └── Info.plist / .entitlements / AppIcon.icns
├── SafariExtension/                  # Safari Web Extension + 原生 handler
│   ├── SafariWebExtensionHandler.swift
│   ├── Info.plist / .entitlements
│   └── Resources/
│       ├── manifest.json             # MV3，nativeMessaging 权限
│       ├── content.js                # Option+Click 拦截与图片提取
│       ├── background.js             # JS → 原生消息桥
│       ├── popup.html / popup.js     # Safari 里的设置弹窗
│       └── icon-*.png
├── build_without_xcode.sh            # 免 Xcode 构建（推荐）
├── build.sh                          # 有 Xcode 时的构建脚本
├── dist/                             # 免 Xcode 构建的产物
└── scripts/generate_icons.py         # 重新生成图标
```

## 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| 扩展列表里看不到 Option Click Saver | 没勾「允许未签名的扩展」，或 App 没被系统注册；把 App 放进「应用程序」并打开一次，重启 Safari 后重新勾选该开关 |
| 重启 Safari 后扩展开关失效 | Safari 17+ 的「允许未签名的扩展」在退出时会重置，每次启动都要重新勾 |
| 页面提示「原生端没有响应」 | 扩展未启用，或未勾选「允许未签名的扩展」；重启 Safari 后重试 |
| 提示「HTTP 403，可能是防盗链限制」 | 站点做了 Referer 校验；少数站点无法直链下载，可右键手动另存 |
| Blob 图片提示无法读取 | 页面用 canvas 动态生成且禁止 fetch；该场景请手动保存 |
| 选照片后权限状态一直是「尚未授权」 | 扩展进程弹权限框可能不生效；在弹窗点「系统设置」→ 隐私与安全性 → 照片 → 允许 Option Click Saver |
| 修改设置后不生效 | 设置由扩展弹窗写入 App Group（用户级）；关闭并重新打开弹窗即可看到最新值 |
| 重装后设置还在吗 | 在。配置存在用户级 App Group 容器，不在 App 沙盒里，更新/重装都会保留 |
| 下载文件夹里出现 `-2`、`-3` | 已有同名文件，自动避免覆盖（符合「不建子目录、平铺保存」） |

## 安全与权限说明

- 容器 App 与扩展都启用沙盒；实际的文件写入只发生在原生扩展中
- 图片下载时携带当前页面 Referer，仅用于兼容防盗链；不上传任何数据
- 保存到照片使用 add-only 权限，不读取现有照片内容
- 设置由扩展弹窗通过原生消息读写 App Group（用户级，重装保留），本地沙盒仅作兜底与旧版迁移来源，容器 App 不参与

## 当前校验状态

- JS 语法：`node --check` 全部通过；manifest.json JSON 解析通过
- Swift：两个 target 均通过 `swiftc -typecheck`
- plist / entitlements / pbxproj：`plutil -lint` 通过；工程内部引用检查 0 错误
- **免 Xcode 构建已实际跑通**：`build_without_xcode.sh` 成功产出 `.app`，内嵌扩展签名验证通过，App 已启动且进程正常
- 设置弹窗改为在 Safari 内完成；原生 handler 新增 `setSettings` / `requestPhotoAccess` / `openPhotosSettings` / `openSafariPreferences` 消息
- 尚未在 Safari 中做端到端点击保存验证（需要浏览器交互）；如启用后不生效，先检查「允许未签名扩展」与照片权限
