# Safari 图片保存（#06）

在 Safari 中**按住 `Option` 点击任意图片**，图片自动保存到：

- **下载文件夹**（默认）— 平铺保存到 `~/Downloads`，不建子目录；同名自动加 `-2`、`-3`
- **照片 App** — 通过 PhotoKit 写入系统「照片」图库

默认位置在 **Safari 工具栏的扩展弹窗**里切换。设置写入 App Group（`group.com.optionclicksaver.app`），用户级、重装保留。

## 扩展随工具箱一起装

本模块没有独立 App。执行 `./build.sh`（含 `06` 或用 `all`）时，根构建脚本会把这里的原生扩展编成 `SafariExtension.appex` 内嵌到 `Mac 工具箱.app/Contents/PlugIns/`。装一次工具箱，扩展就跟着注册，无需单独构建。

选择性打包不含 `06` 时不会内嵌该扩展。

### 首次在 Safari 启用

1. Safari → 设置 → 高级 → 勾选「显示网页开发者功能」
2. Safari → 设置 → 开发者 → 勾选「允许未签名扩展」（**退出 Safari 会重置，每次重开都要重勾**）
3. Safari → 设置 → 扩展 → 勾选「SafariExtension」
4. 按住 `Option` 单击网页图片即可保存

> Safari 默认忽略未签名扩展。扩展用 ad-hoc 签名（本地开发路径），所以第 2 步不勾的话扩展根本不出现在列表里——这是正常现象，不是构建失败。容器 App 保持固定自签名证书以维持辅助功能授权，不声明 `com.apple.developer.web-extension` 受限 entitlement（自签名带上会无法启动）。

## 工作原理

Safari 不支持 `browser.downloads` API，纯 Web 扩展无法写下载文件夹，因此采用 Apple 官方的 Web Extension + 原生 handler 架构：

```
<img> --Option+Click--> content.js --sendMessage--> background.js
      --sendNativeMessage--> SafariWebExtensionHandler.swift
      --URLSession 下载--> ~/Downloads 或 PHPhotoLibrary
```

- `OptionClickSaver/OptionClickSaver/AppSettings.swift` — 容器与扩展共用的设置（App Group）
- `SafariExtension/SafariWebExtensionHandler.swift` — 下载、校验格式、写文件/照片
- `SafariExtension/Resources/` — MV3 manifest、content.js、background.js、弹窗

支持 `<img>`（含 `srcset` 的 `currentSrc`）、`<svg><image>`、叶子节点 `background-image`、`blob:`/`data:`；格式 JPEG/PNG/GIF/WebP/BMP/HEIC/TIFF/SVG，单张上限 60 MB。

## 常见问题

| 现象 | 处理 |
| --- | --- |
| 扩展列表里看不到 | 没勾「允许未签名扩展」；重启 Safari 后需重新勾（开关会自动重置） |
| 提示「原生端没有响应」 | 扩展未启用或未勾允许未签名；重启后重试 |
| HTTP 403 | 站点防盗链；少数站点无法直链，请右键另存 |
| 照片权限一直「尚未授权」 | 扩展进程弹权限框可能不生效，去 系统设置 → 隐私与安全性 → 照片 手动允许 |
