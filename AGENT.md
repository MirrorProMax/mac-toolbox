# AGENT.md — 工作空间协作约定

本文件是本仓库的协作规范。任何 AI Agent / 维护者在修改本仓库前必须先读取并遵守。

## 1. 仓库定位

- 本仓库是一个**面向开源**的 macOS 工具集合（Monorepo），目标是把多个独立小工具逐步整合为一个 App 的多套功能。
- 每个独立工具放在 `Modules/<模块名>/` 下，保留原有目录结构、构建脚本、README 与许可证。
- 统一 App 外壳在 `App/`，构建脚本为根目录 `build.sh`；菜单栏常驻只有主图标，自适应居中按需额外显示图标。
- **功能编号体系**：每套功能在 `App/ToolboxFeature.swift` 的 `ToolboxFeature` 枚举里有唯一编号（01–06），菜单、总设置窗口、文件功能选择弹窗共用，禁止在别处硬编码编号。新增功能时在此追加 case，编号顺延，并同步更新菜单与设置面板。
- 总设置窗口 `App/ToolkitSettingsView.swift` 左侧按编号列出功能，右侧显示对应设置；菜单和设置中的编号必须一致。
- 新增「文件类功能」时实现 `App/FileFeature.swift` 的 `FileFeature` 协议，并在 `FileFeatureRegistry` 注册；拖放容器会自动列出候选功能，其编号取自 `ToolboxFeature`。
- 当前模块：
  - `Modules/WindowResetter/` — 窗口复位器（Swift / AppKit，菜单栏工具）
  - `Modules/MediaAssistant/` — 媒体助手（Swift，音量/亮度 DDC 控制 + HomePod 输出恢复）
  - `Modules/MacExitLock/` — Mac 退出锁（Swift，长按 ⌘Q 防误退出）
  - `Modules/PDFWidthAligner/` — PDF 宽度对齐工具（Python + PyMuPDF）
  - `Modules/SafariImageSaver/` — Safari Option+点击保存图片扩展（Swift + WebExtension）

## 2. 脱敏红线（必须遵守）

本仓库准备开源，**严禁**把以下信息写入任何被 Git 跟踪的文件：

- 真实姓名、个人用户名、公司/团队内部代号（任何非占位符的实名或内部代号）。
- 私人邮箱、手机号、代码托管平台的个人账户主页或私有仓库地址。
- 本机绝对路径（任何形如 `/Users/<用户名>/...` 的路径）以及任何包含本机用户名、主机名、序列号、设备 UID 的内容。
- API Key、Token、密码、签名证书、SSH 私钥内容、`.p12`、`.p8` 等凭据。
- 内部工作区目录、交接文档中的内部状态记录、未脱敏的排障日志。

统一使用的占位符：

| 类型 | 占位符 |
| --- | --- |
| 组织 / 作者 | `MacToolkit Contributors` 或 `your-org` |
| 邮箱 | `opensource@example.com` |
| 仓库地址 | `https://github.com/your-org/mac-toolkit` |
| Bundle ID | `com.example.mactoolkit.*` |
| 设备 UID | `XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX` |

提交前必须运行 `AGENT.md` 第 5 节的安全扫描。

## 3. Git 工作流

- 开工前先执行 `git pull --ff-only` 同步远端；如本地有未提交改动，先确认再处理。
- 每完成一个逻辑步骤后及时 `git commit`，有远端时执行 `git push`。
- Commit message 使用中文，格式：`类型: 简短描述`，类型包括 `feat` / `fix` / `docs` / `chore` / `refactor` / `security`。
- **不要**使用 `git push --force` 覆盖远端历史，除非用户明确要求。
- 不要在提交信息里写真实姓名或邮箱。
- 本工作空间目前为全新仓库，尚无远端；添加远端后需按上述约定同步。

## 4. 代码与文件约定

- 文档与注释使用简体中文；代码标识符使用英文。
- 构建产物、缓存、日志、`.DS_Store`、`.workbuddy/` 一律不入库，统一由根 `.gitignore` 管理。
- 新增模块必须包含：
  1. `README.md`（功能、构建、权限、隐私说明）
  2. `LICENSE`（或与根许可证保持一致并注明）
  3. 必要的 `.gitignore`
  4. 不依赖本机绝对路径的构建脚本
- `Modules/WindowResetter/.github/workflows/release.yml.example` 是发布工作流模板，改回 `.yml` 启用前必须核对 Secrets 名称为占位符，且不含任何真实凭据。
- 整合层已落地在 `App/`（统一 App 外壳、带编号的总设置界面、模块调度）；模块源码仍以复用方式参与编译，不为整合而复制第二份。
- **签名身份必须稳定**：`build.sh` 优先用本机固定自签名证书 `MacToolkit Local Signing`（由 `scripts/setup-signing.sh` 生成，私钥只进钥匙串、禁止入库），其次才 ad-hoc。禁止把 ad-hoc 当默认发布方式——其 cdhash 每次构建都变，会让辅助功能等 TCC 授权静默失效、反复弹框。CI / 发布时用 `SIGN_IDENTITY` 指定 Developer ID 证书。
- **安装位置固定**：`build.sh` 构建后自动安装到 `/Applications/Mac 工具箱.app` 并替换旧实例。TCC 授权同时绑定签名身份与 App 路径，禁止让用户从 `build/` 等临时目录运行正式 App，否则路径变化会导致授权再次失效。

## 5. 发布前检查清单

在本地另写一个临时脚本（不要提交进仓库）进行扫描，检查以下模式是否有命中：

- 真实姓名 / 个人用户名 / 内部代号的字面量
- 私人邮箱、手机号、代码托管平台的个人主页或私有仓库域名
- `/Users/` 开头的本机路径、设备 UID、序列号
- 任何 Token / API Key / 证书内容（`BEGIN PRIVATE KEY` 等）

扫描命中时先判断是否合理（例如 `example.com` 占位符），确认无敏感信息后再发布。同时检查：

```bash
# 大文件 / 构建产物扫描（应无二进制产物）
find . -type d \( -name .git -o -name build -o -name .build -o -name .venv -o -name dist -o -name .workbuddy \) -prune -o -type f -size +5M -print

# 工作区状态
git status --short
```

## 6. 与其他工具协作

- 涉及 Office 文档（docx/xlsx/ppt）、思维导图等任务，按系统提供的 Office 路由 Skill 处理。
- 涉及网页自动化时使用浏览器 Skill，不要把本机登录态写入仓库。
