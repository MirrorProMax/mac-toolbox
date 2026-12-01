# Mac 工具箱 · MacToolkit

一个 macOS 菜单栏 App，把多个实用小工具整合为同一个 App 的多套功能。**菜单栏常驻只有「工具箱」一个图标**；只有开启「自适应居中」时，才单独额外显示一个居中状态图标。

当前已整合：窗口复位 / 自适应居中、媒体助手、Mac 退出锁、PDF 宽度对齐。Safari 图片保存因是 Safari Web Extension，仍需独立构建与启用，菜单中提供引导。

> 所有模块均已脱敏：不含个人姓名、私人仓库地址、本机路径、设备标识或凭据。

## 功能编号

为便于在菜单、设置窗口和沟通中指代，每套功能都有唯一编号（定义在 `App/ToolboxFeature.swift`，三处共用）：

| 编号 | 功能 | 入口 |
| --- | --- | --- |
| 01 | 复位当前窗口 | 工具箱菜单、自适应居中图标 |
| 02 | 自适应居中 | 工具箱菜单开关；开启时额外显示独立图标 |
| 03 | 媒体助手 | 工具箱菜单子菜单、设置窗口 |
| 04 | 退出锁 | 工具箱菜单子菜单、设置窗口 |
| 05 | PDF 宽度对齐 | 拖文件到工具箱图标；设置窗口 |
| 06 | Safari 图片保存 | Safari 扩展，菜单/设置窗口提供构建引导 |

## 模块一览

| 模块 | 目录 | 语言 / 技术 | 功能 |
| --- | --- | --- | --- |
| 窗口复位器 | `Modules/WindowResetter` | Swift · AppKit / SwiftUI | 菜单栏点击复位/切换当前窗口；自适应居中；多屏、台前调度、竖屏适配 |
| 媒体助手 | `Modules/MediaAssistant` | Swift · CoreAudio / IOKit DDC | 亮度/音量键控制外接显示器；HomePod 输出掉线后自动恢复 |
| Mac 退出锁 | `Modules/MacExitLock` | Swift · AppKit / CGEventTap | 长按 ⌘Q 才真正退出，防止误触关闭工作中的应用 |
| PDF 宽度对齐工具 | `Modules/PDFWidthAligner` | Python · PyMuPDF | 把 PDF 所有页面按最宽页等比对齐，支持拖放 |
| Safari 图片保存扩展 | `Modules/SafariImageSaver` | Swift · Safari WebExtension | 在 Safari 中 Option + 点击图片，保存到下载文件夹或照片 App |

每个模块都有独立的 `README.md`，包含功能说明、构建方式、权限要求与隐私说明。

## 构建统一 App

```bash
git clone https://github.com/your-org/mac-toolkit.git
cd mac-toolkit
./build.sh                  # 本机架构，安装到 /Applications/Mac 工具箱.app
./build.sh --universal      # 发布用：arm64 + x86_64 双架构
```

构建会编译 `App/` 下的统一外壳与 `Modules/` 中可复用的 Swift 源码，把 PDF 对齐脚本打包进 App，然后**自动安装到「应用程序」目录**（启动时退出旧实例再替换）。首次运行需在「系统设置 › 隐私与安全性 › 辅助功能」勾选「Mac 工具箱」。

### 代码签名与权限持久化（重要）

macOS 把「辅助功能」等 TCC 权限绑定在 App 的**代码签名身份**上，而不是图标或路径：

- 用 ad-hoc 签名（`codesign -s -`）时，签名身份就是二进制哈希（cdhash）。每重新编译一次哈希就变，系统视作新 App，已授予的权限**静默失效**——系统设置里的开关还亮着，App 内却一直显示未授权、反复弹授权框。
- 本项目 `build.sh` 会优先使用本机钥匙串里的固定自签名证书 `MacToolkit Local Signing`，签名身份变为「bundle id + 证书指纹」，跨构建恒定。**授权一次后，后续重新编译不再失效。**

首次配置（每台机器一次）：

```bash
./scripts/setup-signing.sh   # 生成并导入本地固定证书（私钥只进钥匙串，不入仓库）
./build.sh
```

切换签名身份后需重新授权一次：若系统设置里旧的「Mac 工具箱」开关仍亮着却无效，先删除该条目，再打开 App 重新勾选；或在终端执行 `tccutil reset Accessibility com.example.mactoolkit.app` 后重新授权。

自签名证书只解决本地权限持久化，**不能**消除 Gatekeeper「未验证开发者」警告；正式发布仍需 Apple Developer ID 证书 + 公证，可用 `SIGN_IDENTITY="..." ./build.sh` 指定。

## 菜单栏与拖放

- **主图标（工具箱）**：左键点击展开菜单，每项都带功能编号（01–06），与设置窗口一一对应；另有设置、关于、退出。
- **自适应居中图标**：仅在「自适应居中」开启时额外出现；左键点击直接复位当前窗口，**不带菜单**（所有菜单统一由工具箱图标提供）。
- **设置窗口**：左侧是按编号排列的功能列表（00–06），右侧显示对应功能的设置或说明，切换功能时编号保持一致。
- **拖入文件**：把 PDF / 文件夹拖到工具箱图标上，菜单栏下方会展开一个**文件收集容器**，可继续拖入多个文件；松手后点「选择要使用的功能」，从弹窗中选择处理方式（目前为 05 PDF 宽度对齐，后续可扩展）。容器不会依赖 Dock 图标。

PDF 宽度对齐功能需要 Python 3 与 PyMuPDF：`python3 -m pip install --user pymupdf`。也可用环境变量 `MACTOOLKIT_PYTHON` 指定带 PyMuPDF 的 Python 路径。

各模块也可按自身 README 单独构建；模块产物目录已加入 `.gitignore`。

## 权限与隐私

- 需要「辅助功能」权限的模块：窗口复位器、Mac 退出锁、媒体助手（拦截媒体键）。
- Safari 图片保存扩展需要用户在 Safari 设置中手动启用，并按需授权照片库。
- 所有模块默认不联网、不上传数据；偏好设置只存本机 `UserDefaults` 或本地配置文件。
- 各模块的具体隐私说明见其 README；窗口复位器另有 `PRIVACY.md`。

## 仓库结构

```
.
├── AGENT.md              # Agent / 维护者协作规范与脱敏红线
├── README.md             # 本文件
├── LICENSE               # MIT 许可证
├── build.sh              # 统一 App 构建脚本
├── App/                  # 统一 App 外壳：菜单栏、拖放容器、功能路由
│   ├── main.swift
│   ├── ToolkitAppDelegate.swift
│   ├── ToolboxFeature.swift       # 功能编号统一定义（菜单/设置/弹窗共用）
│   ├── ToolkitSettingsView.swift  # 带编号导航的总设置窗口
│   ├── MenuBarController.swift
│   ├── DropCollectorPanel.swift
│   ├── FileFeature.swift
│   ├── PDFWidthAlignFeature.swift
│   ├── MediaAssistantService.swift
│   └── ExitLockService.swift
└── Modules/              # 各功能模块源码（供统一 App 复用）
    ├── WindowResetter/
    ├── MediaAssistant/
    ├── MacExitLock/
    ├── PDFWidthAligner/
    └── SafariImageSaver/
```

## 开源前须知

- 所有对外链接、组织名、邮箱均为占位符（`your-org`、`opensource@example.com`）。正式发布前请替换为真实值，详见 `AGENT.md`。
- `Modules/WindowResetter/.github/workflows/release.yml.example` 是发布工作流模板，启用前需确认 Secrets 配置正确。
- 如需保留原模块的独立 Git 历史，请从原仓库单独获取；本仓库为脱敏后的全新历史。

## 许可证

[MIT](LICENSE) © MacToolkit Contributors
