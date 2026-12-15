# AGENT.md — 工作空间协作约定

本文件是本仓库的协作规范。任何 AI Agent / 维护者在修改本仓库前必须先读取并遵守。

## 1. 仓库定位

- 本仓库是一个**面向开源**的 macOS 菜单栏 App，采用**宿主 + 可插拔模块**架构。
- `App/` 是宿主层，**稳定不变**：只依赖 `ToolboxModule` 能力与 `ModuleCapabilities` 契约，不 import 任何具体模块。菜单、设置、独立图标、文件处理、扩展引导、生命周期各通道按能力过滤消费，全部遍历 `ModuleRegistry` 生成。唯一例外是 #07 的四个独立 helper 进程由 `App/StatusHelperHost.swift` 管理（多进程生命周期必须挂接在 App 启动 / 退出点）；仅打包 #07 时编译该文件并定义 `INCLUDE_STATUS_HELPERS`，其它模块禁止照此往宿主加专属代码。
- 每个功能是一个独立目录 `Modules/<模块名>/`，自带 `manifest.json`（编号、名称、符号、源文件列表、资源、模块类名）。核心公共代码在 `Modules/Core/`，始终参与编译。
- `build.sh` 扫描 manifest，`scripts/gen_modules.py` 收集选中模块源码并生成 `build/.generated/GeneratedModules.swift` 注册表（构建产物，不入库）。打包时用 `--modules 01,03` 指定要包含的模块；`Core` 自动包含。
- **能力契约**：`App/ToolboxModule.swift` 的 `ModuleCapabilities` 定义六项能力：`.menu`（`MenuSpec`）、`.settings`（`SettingsSpec`）、`.fileHandling`（`FileHandlingSpec`）、`.statusItem`（`StatusItemSpec`）、`.browserExtension`（`BrowserExtensionSpec`）、`.lifecycle`（`LifecycleSpec`）。模块声明哪些能力就提供哪些 spec；复合模块声明多项即可。
- **⚠️ Spec 属性必须显式标注可选类型**：协议里所有 spec 都是 `XxxSpec?`，协议扩展给了默认 `nil` 实现。模块类里若写 `let settingsSpec = SettingsSpec {...}`（Swift 推断为非可选 `SettingsSpec`），**不会覆盖协议要求**，而是静默落到协议扩展的默认 `nil`，导致菜单/设置/图标/文件全部消失且无编译错误。必须写成 `let settingsSpec: SettingsSpec? = ...`。同理 `menuSpec`、`statusItemSpec`、`lifecycleSpec`、`fileHandlingSpec`、`browserExtensionSpec`。
- **⚠️ 多能力查询**：`OptionSet.contains([.a, .b])` 要求「同时具备 a 和 b」，不是「任一」。`ModuleRegistry.modules(with:)` 内部统一用交集非空判断，单值和多值传入都正确；不要在别处直接用 `contains` 传多值。
- **⚠️ 未授权时禁止轮询 Accessibility（硬性红线）**：macOS 15 对「未授权却访问其他 App 窗口」的反应是弹「设备控制和数据访问」对话框。任何高频（按帧 / 100ms 级）调用 `AXUIElement*` 的运行时，必须在 `AXIsProcessTrusted()` 为 false 时**完全不碰 AX API**，只保留一个 ≤1s 的 `AXIsProcessTrusted()` 状态探测，授权后再启动真正的轮询。启动与轮询过程中一律不调 `AXIsProcessTrustedWithOptions(prompt: true)`，授权框只由用户显式点击（设置里的「去授权」按钮 / 打开功能开关）触发并节流。违反这条会出现「点拒绝 → 一个轮询周期后再次弹窗」的无限刷屏。
- **新增功能 = 加模块**：建目录 + `manifest.json` + 实现 `ToolboxModule` 的类（声明 `capabilities` 并提供对应 spec）。禁止为新增功能修改 `App/` 宿主代码；禁止在宿主里硬编码功能编号或类名。新增能力时先在 `ModuleCapabilities` 加一项，再在宿主侧补 consumer。
- **功能编号**写在模块的 `manifest.json` 和模块类的 `code` 属性里（纯数字，如 `01`）；菜单与设置统一显示协议给出的 `displayCode`（带 # 前缀，如 `#01`）。#01–#08 已分配（#07 曾属于 HomePodConnect、2026-12-04 移除后于 2026-12-10 复用给系统监控；主编号可按用户决定复用，不再绝对禁止），#08 于 2026-12-13 分配给网页文件服务（同日由 WebDAV 方案改为 HTTPS 网页方案），新增从 #09 顺延。模块内并列的独立功能用**子功能编号**（`#01-1`、`#02-2` 等），用于源码 / 文档 / 沟通，不影响 `code` / 排序 / 偏好键；菜单只显示主编号（`#01` / `#02`），设置面板可用带编号的标签页呈现（#07 的四个页签是 `1. CPU` / `2. GPU` / `3. 内存` / `4. 温度`）。子功能移除后**编号紧凑重排**（2026-12-07 用户决定，推翻此前「子编号不复用」约定）。
- 文件类功能实现 `App/FileFeature.swift` 的 `FileFeature` 协议，在所属模块的 `FileHandlingSpec` 中提供，拖放容器自动列出。
- **Safari 扩展内嵌**：`#05` 的 `.appex` 由 `build.sh` 编译后塞进 `Contents/PlugIns/`，工具箱自身即容器 App。签名分层：扩展 ad-hoc（Safari「允许未签名扩展」识别），容器用固定自签名证书。**容器绝对不能带 `com.apple.developer.web-extension` entitlement**——那是受限 entitlement，自签名带上会被系统拒绝启动（Launch failed 163）；本地开发靠 Safari 开发者设置里的「允许未签名扩展」开关，无需 Apple 开发者账号。选择性打包不含 `05` 时不内嵌。
- **跨模块共用代码必须放 `Modules/Core/`**（如窗口操作 `WindowManager`、配置 `Preferences`、设置面板公共 UI `SettingsUI.swift`、菜单项工厂 `MenuItemFactory.swift`、DDC/按键/音频引擎 `DDCController` / `KeyMonitor` / `NativeLevel` / `MediaLevelService`）。禁止在 feature 模块间直接互相引用，否则选择性打包会编译失败。新增设置面板前先看 `SettingsUI.swift` 是否已有可复用组件（`NumberRow` / `PermissionStatusView` / `integerFormatter` / `settingsUnitNote`）。
- **多路功能共用一套引擎时，用 Core 的运行时服务按偏好开关隔离**：`MediaLevelService` 让 #02-1 亮度与 #02-2 音量共用 DDC/按键引擎；#02 模块一次 `start(brightnessAvailable: true, volumeAvailable: true)` 登记两条通道，再由各自 Preferences 开关决定是否接管对应键。未启用的通道放行给系统。新增同类拆分功能照此模式。
- **每个模块目录都有自己的 `AGENT.md`**：进入某个模块前必须先读它，里面写清了该模块的编号、能力/spec、源文件职责、偏好键、核心算法、踩坑与验证方式。本文件只讲跨模块通用约定，模块细节以各自的 `AGENT.md` 为准。
- 当前模块：
  - `Modules/Core/` — 公共基础（配置、窗口操作、忽略列表、通知、设置 UI、菜单工厂、DDC/按键/音频共享引擎），始终编译
  - `Modules/WindowManagement/`（#01）— 窗口管理：#01-1 自适应居中 + #01-2 复位窗口 + #01-3 激活对齐，复合模块（独立图标由宿主按 `.statusItem` 能力统一管理）
  - `Modules/DisplayManagement/`（#02）— 显示器管理：#02-1 亮度、#02-2 音量、#02-3 接入 Home Assistant（MQTT，含睡眠/唤醒）、#02-4 解锁自动 Sidecar（无外接屏时自动连 iPad，SidecarCore 私有框架动态调用）；#02-2 家庭灯跟随已移除。2026-12-07 编号重排（页签连续化，HA/Sidecar 前移为 3/4）；同日 **HomePod 自动切回整体移除**（连同 Core 的 `AudioMonitor`），#02-2 只剩音量控制
  - `Modules/MacExitLock/`（#03）— 退出锁（拦截 ⌘Q）
  - `Modules/PDFWidthAligner/`（#04）— PDF 宽度对齐（原生 PDFKit，零外部依赖）
  - `Modules/SafariImageSaver/`（#05）— Safari Option+点击保存图片扩展
  - `Modules/EjectLock/`（#06）— 推出键自定义（长按锁屏 / 单击打开应用，默认 Siri；自带独立 HID 监听）
  - ~~`Modules/HomePodConnect/`~~ 已移除（2026-12-04）：AirPlay 设备只在投音活跃时出现在 CoreAudio 列表，HomePod 空闲时程序化切换无解。原 #07 编号已于 2026-12-10 复用给系统监控。
  - `Modules/WebDAVService/`（#08）— 网页文件服务：HTTPS + 账号密码 + 多个共享文件夹，iPhone Safari 直接浏览 / 上传 / 下载；自签证书可刷新 / 导出 / 隔空投送。2026-12-14 去掉 URL 令牌（HTTPS + 账号密码已够）。Apple「文件」App 内置服务器只支持 SMB，故不走 WebDAV。目录名保留历史。详见模块 `AGENT.md`。
  - `Modules/SystemMonitor/`（#07）— 系统监控：#07-1 CPU / #07-2 GPU / #07-3 内存压力 / #07-4 芯片温度，设置面板四个选项卡、每页一个「启用」开关。四个圆环是四个独立 helper App 的图标（独立 bundle ID + `autosaveName`，可各自 ⌘ 拖动排序），放在主 App 的 `Contents/Library/LoginItems/`，由 `App/StatusHelperHost.swift` 用 `Process` 拉起；开关真相源是共享 plist，不走 App Group、不走 `statusItemSpecs`。呈现值以插值动画平滑过渡（底层采样节奏不变）；温度走 IOHID 私有接口在后台队列采样（全扫约 42ms，不阻塞主线程）。详见模块 `AGENT.md`。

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
| 组织 / 作者 | `MirrorProMax` / `MacToolbox Contributors` |
| 邮箱 | `opensource@example.com`（占位） |
| 仓库地址 | `https://github.com/MirrorProMax/mac-toolbox` |
| Bundle ID | `com.example.mactoolbox.*` |
| 设备 UID | `XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX` |

提交前必须运行 `AGENT.md` 第 5 节的安全扫描。

## 3. Git 工作流

- **⚠️ 改完必须重建并确认重启（完成标准）**：任何 `.swift` / `manifest.json` / `build.sh` / 资源改动后，必须执行 `./build.sh`，并用 `pgrep -fl "/Applications/Mac 工具箱.app/Contents/MacOS/"` 确认新进程活着。**只改源码不重建 = 改动没发生**：用户跑的是 `/Applications` 里的旧二进制，菜单栏 App 没有 Dock 图标，很容易误以为"已经好了"。构建输出里必须有 `==> 启动工具箱` 与 `自检通过：PID ...`，没有就是没重启。禁止以"代码改好了 / 编译通过"作为交付标准。
- **这条规则由脚本强制，不靠自觉**（2026-12-03）：`build.sh` 安装后①确认进程真的存在（`open` 返回 0 不代表没崩，等待 5s 后可重试一次）②确认跑的是刚装的可执行文件（按完整路径匹配，目录内还有旧名字进程 → 判失败）③做陈旧检查（任何源码 / 清单 / 资源比安装的二进制新 → 判失败）。命中任一条即 `exit 1`，不再静默"构建成功"。**注意 `set -eo pipefail`：`pgrep | head` 在无匹配时会让脚本直接中断，必须写 `|| true`**——这个坑已经踩过一次，表现为脚本在"==> 启动工具箱"后无声退出。
- **自查命令**：`./scripts/status.sh`，只读，输出安装时间 / 大小、比二进制新的源码文件、运行中的 PID；一致时退 0，不一致退 1。用户随时可自己核对，不必依赖对话里的结论。
- **第三道闸门（仓库级，2026-12-03）**：`.githooks/pre-commit` 在提交时校验「已安装二进制不早于所有源码」，否则 `exit 1`。暂存区只有文档 / 非源码改动时不拦截。`build.sh` 每次构建会幂等执行 `git config core.hooksPath .githooks`，clone 后自动生效。**因此：改了源码不构建，连 commit 都过不去**——不要把这条改成 `--no-verify` 绕过。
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
- 整合层已落地在 `App/`（宿主外壳、能力契约、注册表驱动的总设置界面）；模块源码按 manifest 参与编译，不为整合而复制第二份。新增功能只加模块目录，不改 `App/`。
- **宿主主菜单**：`ToolboxAppDelegate.buildMainMenu()` 在 `applicationWillFinishLaunching` 里给 App 配完整 `NSApp.mainMenu`（App/文件/编辑/窗口）。菜单栏 App（LSUIElement）默认无主菜单，Cmd+W（关闭窗口）、Cmd+M（最小化）、Cmd+C/V/X/A/Z 等标准键等效全靠主菜单菜单项提供——缺了它窗口收不到这些命令。窗口类 action 用 `performClose:` / `performMiniaturize:` / `performZoom:`，target 留空走第一响应者链自动作用于 keyWindow。accessory 状态下菜单栏不显示但键等效照常生效，切 `.regular` 才显形。别退回 `NSEvent` 局部监听那种补丁。#03 退出锁的 Cmd+Q 拦截在 CGEventTap 层（早于 AppKit 分发），与主菜单键等效不冲突。
- **Dock 图标（activation policy）**：菜单栏 App 平时 `.accessory`（无 Dock 图标、无运行白点），有常规窗口（设置/关于/快速设置）可见时临时切 `.regular`（Dock 出现图标），窗口全关切回 `.accessory`。`ToolboxAppDelegate.updateActivationPolicy(excluding:)` 是唯一切换点，状态存在 `showingRegularWindows`。**坑**：AppKit 只有 `NSWindow.willCloseNotification`，触发时该窗口 `isVisible` 仍是 `true`，若直接数 `isVisible` 会误判「还有可见窗口」而不切回 accessory，Dock 白点常亮——所以 `windowWillClose` 调 `updateActivationPolicy(excluding: win)` 把正在关的窗口显式排除。菜单栏 `toggleSettings` 走 `orderOut` 不走 close，它自己紧接着调 `updateActivationPolicy()` 即可。切换会写 `Diag.log`（grep `activationPolicy` 可核对）。别退回只监听 willClose 又不去重排除的写法。
- **应用图标**：矢量源图 `Resources/AppIcon.svg`，改图后跑 `./scripts/make_icon.sh` 生成 `Resources/AppIcon.icns`（入库）；`build.sh` 把它拷进 `Contents/Resources/`，`App/Info.plist` 用 `CFBundleIconFile` 声明。生成脚本只依赖系统自带 `swiftc` / `iconutil`。
- **独立图标首次生成顺序（按编号动态）**：目标屏幕从左到右 = 模块编号升序 + 工具箱恒最右（当前 `窗口复位(#01-2) → CPU → GPU → RAM → TMP → 工具箱`）。NSStatusBar 把新图标插到最左，故创建按编号逆序：工具箱最早建（`MenuBarController`），helper 图标由 `StatusHelperHost.launchAll()` 倒序拉起，宿主独立图标（`statusItemSpecs`）的创建时机由 `ToolboxAppDelegate.hostIconCreationDelay()` 按编号比较动态推导——host 最小编号小于 helper 最小编号则延迟到 helper 入栏后（晚建排左），大于则立即建（早建排右）。**用户改模块编号（如窗口复位 #01→#08）时顺序自动跟随，禁止再写死具体编号/图标名的调度**。提供 helper 图标的模块实现 `StatusHelperProvider`（声明 `helperIndicatorCount`）即可参与推导。helper 进程异步上屏，同侧内精确次序靠各源自身 `reversed()`。`autosaveName` 记住位置后此顺序失效，以 ⌘ 拖动实际位置为准。
- **签名身份必须稳定**：`build.sh` 优先用本机固定自签名证书 `MacToolbox Local Signing`（由 `scripts/setup-signing.sh` 生成，私钥只进钥匙串、禁止入库），找不到时回退到改名前的 `MacToolkit Local Signing` 以保留已授予的 TCC 授权，最后才 ad-hoc。禁止把 ad-hoc 当默认发布方式——其 cdhash 每次构建都变，会让辅助功能等 TCC 授权静默失效、反复弹框；且 ad-hoc 构建过一次就可能让固定证书的旧授权失效，需要用户重新授权一次。CI / 发布时用 `SIGN_IDENTITY` 指定 Developer ID 证书。
- **安装位置固定**：`build.sh` 构建后自动安装到 `/Applications/Mac 工具箱.app` 并替换旧实例。TCC 授权同时绑定签名身份与 App 路径，禁止让用户从 `build/` 等临时目录运行正式 App，否则路径变化会导致授权再次失效。
- **重建后必定自动拉起**：`build.sh` 会先按**安装目录内的可执行路径前缀**（`/Applications/Mac 工具箱.app/Contents/MacOS/`）识别并 `pkill` 旧实例，安装后**无条件** `open -a` 重新拉起，并轮询 4 秒确认进程真的活着（`open` 返回 0 不代表没崩），失败则重试一次并提示看 `~/Library/Logs/DiagnosticReports`。需要静默构建时加 `--no-launch`。**不要改回按可执行文件名匹配**：改名后旧实例（如 `MacToolkit`）不会被新名字 `MacToolbox` 匹配到，会出现「新版本已安装、旧进程仍在跑」的假生效。**也不要改回「构建前在跑才启动」**：菜单栏 App 没有 Dock 图标，一旦某次 `open` 没成功，状态就会一路传递，之后每次构建都不再启动，用户只看到图标凭空消失。

- **#07 helper 的选择性打包**：`build.sh` 先算 `INCLUDES_STATUS`（`all` 或包含 `07`），仅此时把 `App/StatusHelperHost.swift` 加入主 App 源码、传 `-D INCLUDE_STATUS_HELPERS`，并编译 / 内嵌 / 签名四个 helper App。`ToolboxAppDelegate` 里所有 helper 引用都包在 `#if INCLUDE_STATUS_HELPERS` 内：不含 07 时 `IndicatorKind` / `StatusBridge` 都不参与编译，否则 `--modules 01` 会因为找不到这两个符号直接编译失败。helper 用固定自签名证书 + 空 entitlements（开关走 plist，不用 App Group）；重装前按 `pgrep -f "StatusHelper-"` 杀旧进程，避免累积。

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
