# Mac 工具箱 · MacToolkit

一个 macOS 菜单栏 App，用**模块化架构**把多个小工具聚合成同一 App 的多套功能。菜单栏常驻只有「工具箱」一个图标；开启「自适应居中」时额外显示一个居中图标（由 02 模块自己管理）。

> 所有模块均已脱敏：不含个人姓名、私人仓库地址、本机路径、设备标识或凭据。

## 架构：宿主 + 可插拔模块

```
App/                  宿主层（稳定，新增功能时无需改动）
  ToolkitModule.swift     模块协议：菜单 / 设置 / 文件功能 / 生命周期
  MenuBarController.swift 菜单栏菜单与拖放（遍历模块生成）
  ToolkitSettingsView.swift 设置窗口（遍历模块生成）
  FileFeature.swift       文件功能协议与注册表
  ModuleRegistry.swift    模块注册表
  GeneratedModules.swift  构建期自动生成（不入库）

Modules/              功能模块，每个目录自带 manifest.json
  Core/               公共基础（配置、忽略列表、通知），始终编译
  WindowReset/        01 复位当前窗口
  AdaptiveCenter/     02 自适应居中
  MediaAssistant/     03 媒体助手
  MacExitLock/        04 退出锁
  PDFWidthAligner/    05 PDF 宽度对齐
  SafariImageSaver/   06 Safari 图片保存
Legacy/               历史独立工程归档（不参与编译）
```

**核心机制**：`build.sh` 扫描各模块的 `manifest.json`，把选中模块的源码交给编译器，并生成 `GeneratedModules.swift` 注册表。App 宿主只依赖 `ToolkitModule` 协议，不 import、不硬编码任何具体模块。因此：

- **打包时选模块**：`./build.sh --modules 01,05` 就得到只含这两个功能的 App。
- **新增功能 = 加模块**：建一个 `Modules/<名字>/`，写 `manifest.json`，让模块类实现 `ToolkitModule`，编译即可出现在菜单和设置里，App 层代码零改动。
- **文件层面完全拆分**：01/02 各自独立目录、独立源码、独立设置面板，不再共用。

## 功能编号

编号写在各模块的 `manifest.json` 和模块类里，菜单与设置窗口统一显示：

| 编号 | 功能 | 模块目录 |
| --- | --- | --- |
| 01 | 复位当前窗口 | `Modules/WindowReset` |
| 02 | 自适应居中 | `Modules/AdaptiveCenter` |
| 03 | 媒体助手 | `Modules/MediaAssistant` |
| 04 | 退出锁 | `Modules/MacExitLock` |
| 05 | PDF 宽度对齐 | `Modules/PDFWidthAligner` |
| 06 | Safari 图片保存 | `Modules/SafariImageSaver` |

01 和 02 都带独立开关：01 开启时菜单才显示「复位当前窗口」按钮，02 开启时额外显示一个独立菜单栏图标。开关在各自的设置面板里；关闭时菜单会保留一个「点此开启」入口，不会找不到。

## 构建与打包

```bash
git clone https://github.com/your-org/mac-toolkit.git
cd mac-toolkit

./build.sh                          # 全部模块，安装到 /Applications/Mac 工具箱.app
./build.sh --modules 01,02,05       # 只打包指定模块
./build.sh --modules all --universal # 全部模块 + arm64/x86_64 双架构
SIGN_IDENTITY="..." ./build.sh      # 指定 Developer ID 证书
```

构建自动：解析清单 → 收集模块源码 → 生成注册表 → `swiftc` 编译 → 用固定证书签名 → 安装到「应用程序」（先退出旧实例再替换）。

### 分发定制版

把「App 宿主（`App/` + `build.sh` + `scripts/`）+ 你需要的模块目录 + `Modules/Core/`」发给对方，对方执行 `./build.sh --modules 01,05` 即可生成只含这些功能的 App。也可以使用 `MODULES` 之外的任意编号组合。Core 是公共基础，任何时候都必须包含（脚本已自动包含，无需在 `--modules` 里写）。

### 代码签名与权限持久化（重要）

macOS 把「辅助功能」等 TCC 权限绑定在 App 的**代码签名身份**上：

- ad-hoc 签名（`codesign -s -`）的身份是二进制哈希，每次编译都变 → 权限静默失效、反复弹授权框（系统设置里开关还亮着，App 内却显示未授权）。
- 本项目 `build.sh` 优先用本机固定自签名证书 `MacToolkit Local Signing`（`scripts/setup-signing.sh` 生成，私钥只进钥匙串不入仓库），身份变成「bundle id + 证书指纹」，跨构建恒定，授权一次后不再失效。

TCC 权限还绑定 App 路径，所以固定安装到 `/Applications`，不要从 `build/` 等临时目录运行。切换签名身份或路径后需重新授权一次：在系统设置里删掉旧条目，或终端执行 `tccutil reset Accessibility com.example.mactoolkit.app` 后重新勾选。

自签名只解决本地权限持久化，不能消除 Gatekeeper 警告；正式发布用 Developer ID + 公证。

## 权限与隐私

- 需要辅助功能权限：01 复位、02 自适应居中、03 媒体助手（媒体键）、04 退出锁（拦截 ⌘Q）。
- 06 Safari 扩展需在 Safari 设置中手动启用；05 需要 Python 3 + PyMuPDF（`python3 -m pip install --user pymupdf`，或用 `MACTOOLKIT_PYTHON` 指定解释器）。
- 所有模块默认不联网、不上传数据；偏好只存本机 `UserDefaults`。各模块隐私说明见其 README。

## 开源前须知

- 对外链接、组织名、邮箱均为占位符（`your-org`、`opensource@example.com`），发布前替换，详见 `AGENT.md`。
- `scripts/setup-signing.sh` 生成的私钥只存本机钥匙串，禁止提交；`build/.generated/` 为构建产物，已忽略。
- 本仓库是脱敏后的全新历史。

## 许可证

[MIT](LICENSE) © MacToolkit Contributors
