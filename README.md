# Mac 工具箱 · MacToolkit

一组 macOS 实用小工具的开源集合。每个工具都是独立模块，可单独构建使用；长期目标是把它们整合进同一个 App，成为该 App 的多套功能。

> 所有模块均已脱敏：不含个人姓名、私人仓库地址、本机路径、设备标识或凭据。

## 模块一览

| 模块 | 目录 | 语言 / 技术 | 功能 |
| --- | --- | --- | --- |
| 窗口复位器 | `Modules/WindowResetter` | Swift · AppKit / SwiftUI | 菜单栏点击复位/切换当前窗口；自适应居中；多屏、台前调度、竖屏适配 |
| 媒体助手 | `Modules/MediaAssistant` | Swift · CoreAudio / IOKit DDC | 亮度/音量键控制外接显示器；HomePod 输出掉线后自动恢复 |
| Mac 退出锁 | `Modules/MacExitLock` | Swift · AppKit / CGEventTap | 长按 ⌘Q 才真正退出，防止误触关闭工作中的应用 |
| PDF 宽度对齐工具 | `Modules/PDFWidthAligner` | Python · PyMuPDF | 把 PDF 所有页面按最宽页等比对齐，支持拖放 |
| Safari 图片保存扩展 | `Modules/SafariImageSaver` | Swift · Safari WebExtension | 在 Safari 中 Option + 点击图片，保存到下载文件夹或照片 App |

每个模块都有独立的 `README.md`，包含功能说明、构建方式、权限要求与隐私说明。

## 快速开始

克隆仓库后进入对应模块目录，按该模块 README 构建。各模块互不依赖，可任选其一：

```bash
git clone https://github.com/your-org/mac-toolkit.git
cd mac-toolkit

# 示例：构建窗口复位器
cd Modules/WindowResetter && ./build.sh

# 示例：构建 PDF 宽度对齐工具
cd ../PDFWidthAligner && pip install -r requirements.txt
```

各模块构建脚本默认生成本地产物到模块内的 `build/` 或 `.build/`，这些目录已加入 `.gitignore`。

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
└── Modules/              # 各独立工具模块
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
