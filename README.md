# Mac 工具箱 · MacToolkit

一个 macOS 菜单栏 App，用**模块化架构**把多个小工具聚合成同一 App 的多套功能。菜单栏常驻只有「工具箱」一个图标；模块可声明「独立图标」能力，开启时由宿主额外生成图标（如 #02 复位窗口）。

> 所有模块均已脱敏：不含个人姓名、私人仓库地址、本机路径、设备标识或凭据。

## 架构：宿主 + 可插拔模块

```
App/                  宿主层（稳定，新增功能时无需改动）
  ToolkitModule.swift     能力定义 ModuleCapabilities + 模块协议 + 注册表
  StatusItemManager.swift 独立菜单栏图标的统一创建 / 移除
  MenuBarController.swift 主菜单：消费 .menu 能力
  ToolkitSettingsView.swift 设置窗口：App 通用项 + 消费 .settings / .browserExtension
  ToolkitGeneralSettingsView.swift App 级设置面板（开机启动等）
  LoginItemManager.swift   App 级登录项（SMAppService）
  DropCollectorPanel.swift 拖放文件收集容器
  FileFeature.swift       文件功能协议；消费 .fileHandling
  build/.generated/GeneratedModules.swift  构建期生成（不入库）

Modules/              功能模块，每个目录自带 manifest.json
  Core/               公共基础（配置、窗口操作、忽略列表、通知、设置公共 UI、DDC/按键/音频共享引擎），始终编译
  WindowReset/        #02 复位窗口
  AdaptiveCenter/     #01 自适应居中
  BrightnessControl/  #03 亮度控制
  VolumeControl/      #04 音量控制
  MacExitLock/        #05 退出锁
  PDFWidthAligner/    #06 PDF 宽度对齐
  SafariImageSaver/   #07 Safari 图片保存
  EjectLock/          #08 推出键锁屏
```

**核心机制**：`build.sh` 扫描各模块的 `manifest.json`，把选中模块的源码交给编译器，并生成 `GeneratedModules.swift` 注册表。App 宿主只认识 `ToolkitModule` 协议声明的能力，不 import、不硬编码任何具体模块。因此：

- **打包时选模块**：`./build.sh --modules 02,06` 就得到只含这两个功能的 App。
- **新增功能 = 加模块**：建一个 `Modules/<名字>/`，写 `manifest.json`，让模块类声明能力与实现入口，App 层代码零改动。
- **共用代码放 Core**：配置、忽略列表、窗口操作工具、以及 DDC/CI 显示控制、按键引擎、音频监听都在 `Modules/Core/`，任何编号组合都能独立编译。#03 与 #04 共用这套引擎，但各自有独立开关、菜单和设置，单独打包时不会接管对方的功能键。

## 能力体系：模块如何参与 App

`App/ToolkitModule.swift` 定义 `ModuleCapabilities`，宿主的每个通道只消费自己负责的能力：

| 能力 | 模块提供 | 宿主消费方 | 效果 |
| --- | --- | --- | --- |
| `.menu` | `MenuSpec` | `MenuBarController` | 工具箱菜单出现带编号的功能项 |
| `.settings` | `SettingsSpec` | `ToolkitSettingsView` | 设置窗口左侧出现该编号，右侧显示模块面板 |
| `.fileHandling` | `FileHandlingSpec` | `FileFeatureRegistry` / 拖放容器 | 拖文件到工具箱图标后可选为处理方式 |
| `.statusItem` | `StatusItemSpec` | `StatusItemManager` | 开关开启时额外生成一个独立菜单栏图标 |
| `.browserExtension` | `BrowserExtensionSpec` | `BrowserExtensionPane` | 构建时把 `.appex` 内嵌进工具箱，设置窗口显示启用引导 |
| `.lifecycle` | `LifecycleSpec` | `ToolkitAppDelegate` | App 启动 / 退出时执行模块动作 |

**复合模块**只需声明多项能力。#02 就是例子：`.menu + .settings + .statusItem`。若某个模块想同时拥有独立图标和文件处理，再补一个 `.fileHandling` 并在 `FileHandlingSpec` 里给出功能实例即可，宿主侧不用改一行。

三种形态的现成范例：

- **#06 PDF 宽度对齐**：`.fileHandling + .settings` —— 接收文件并处理。
- **#02 复位窗口**：`.menu + .settings + .statusItem` —— 菜单里是开关，菜单栏上是独立复位按钮（复合）。
- **#07 Safari 图片保存**：`.browserExtension` —— 扩展随工具箱一起构建并内嵌（`Contents/PlugIns/`），装一次 App 即可在 Safari 启用，宿主统一渲染引导。

## 功能编号

编号写在各模块的 `manifest.json` 和模块类里，菜单与设置窗口统一显示：

| 编号 | 功能 | 模块目录 |
| --- | --- | --- |
| #02 | 复位窗口 | `Modules/WindowReset` |
| #01 | 自适应居中 | `Modules/AdaptiveCenter` |
| #03 | 亮度控制 | `Modules/BrightnessControl` |
| #04 | 音量控制 | `Modules/VolumeControl` |
| #05 | 退出锁 | `Modules/MacExitLock` |
| #06 | PDF 宽度对齐 | `Modules/PDFWidthAligner` |
| #07 | Safari 图片保存 | `Modules/SafariImageSaver` |
| #08 | 推出键锁屏 | `Modules/EjectLock` |

#01 和 #02 都带独立开关：菜单里的 #02 是开关（带勾选状态），控制菜单栏上那个独立的「复位窗口」按钮是否显示——复位动作本身就在菜单栏上完成，菜单里不重复放按钮。#01 开关只控制自适应居中的后台监听。两处开关与各自设置面板里的 Toggle 同步。

#03 与 #04 各自带独立开关：#03 管亮度键接管与平滑渐变，#04 管音量 / 静音键与 HomePod 自动切回。关掉其中一个不影响另一个；只打包一个模块时，另一个的键会放行给系统。

**#03 家庭灯亮度跟随**（默认关闭）：让「家庭」里某盏灯的亮度带动显示器亮度，支持区间映射（例如显示器 0~100 对应灯 30~100，灯 65% → 显示器 50%）。macOS 普通 App 无法直接读 HomeKit（需 Catalyst + 受限签名），因此借助系统自带的「快捷指令」：新建一条指令，添加「获取家庭状态 / Get the state of Home」→ 配件选目标灯（灯组选其中一盏）→ 状态选「亮度」，并把结果作为输出；在 #03 设置里点快捷指令按钮（弹出列表可按名称搜索，默认按名称排序）、选中这条指令、设定映射区间与轮询间隔（默认 1500ms）即可。工具只读灯、不回写，不会产生反馈回路。仅读取时需要 Mac 解锁；锁屏时状态显示错误但不会误改亮度。

#08 推出键锁屏：长按罗技 K380 等外接键盘的推出 / Eject 键（默认 1 秒）即锁屏，时长可在设置里调整（200~10000 毫秒），按住不放只锁一次、短按不锁。自带独立 HID 监听，`--modules 08` 单独打包即可使用。锁屏优先调用 `login.framework` 的 `SACLockScreenImmediate`（动态查找，缺失回退 ⌘⌃Q，回退需辅助功能）。

**设置分层**：设置窗口左侧第一项是「App 应用设置」，只放整个应用级别的项目（当前为开机自动启动，状态直接读系统登录项）。编号 #01~#08 的面板只放各自模块的「是否启用」开关与业务参数。新增模块时，App 层设置无需新增任何项目。

**平滑变化**：#02 窗口动画与 #03 亮度渐变共用 `smoothAnimation` 开关和 `animationDurationMs` 时长（默认开启、200ms），在 #02 和 #03 的设置面板都能调整。亮度按 DDC 值缓动到目标档位，连发时新目标接管正在进行的动画；音量仍是瞬时写入。

## 构建与打包

要求 macOS 14.0+（#02 的窗口平滑动画使用与屏幕刷新同步的 `CADisplayLink`）。

```bash
git clone https://gitee.com/MirrorPro/mac-toolbox.git
cd mac-toolkit

./build.sh                          # 全部模块，安装到 /Applications/Mac 工具箱.app
./build.sh --modules 01,02,06       # 只打包指定模块
./build.sh --modules all --universal # 全部模块 + arm64/x86_64 双架构
SIGN_IDENTITY="..." ./build.sh      # 指定 Developer ID 证书
```

构建自动：解析清单 → 收集模块源码 → 生成注册表 → `swiftc` 编译 → 用固定证书签名 → 安装到「应用程序」（先退出旧实例再替换）。打包含 `#07` 时，脚本额外把 Safari 扩展编成 `.appex` 内嵌到 `Contents/PlugIns/`——**扩展随工具箱一起装，不再需要单独构建 OptionClickSaver.app**。扩展用 ad-hoc 签名，首次需在 Safari 开发者设置里勾「允许未签名扩展」。

### 分发定制版

把「App 宿主（`App/` + `build.sh` + `scripts/`）+ 你需要的模块目录 + `Modules/Core/`」发给对方，对方执行 `./build.sh --modules 02,06` 即可生成只含这些功能的 App。`--modules` 接受任意有效编号组合（如只打包 `01,06` 得到「独立图标 + 文件处理」的复合形态；只打包 `07` 得到一个内嵌 Safari 扩展的纯容器 App）。Core 是公共基础，脚本始终自动包含，不需要写在 `--modules` 里。

### 代码签名与权限持久化（重要）

macOS 把「辅助功能」等 TCC 权限绑定在 App 的**代码签名身份**上：

- ad-hoc 签名（`codesign -s -`）的身份是二进制哈希，每次编译都变 → 权限静默失效、反复弹授权框（系统设置里开关还亮着，App 内却显示未授权）。
- 本项目 `build.sh` 优先用本机固定自签名证书 `MacToolkit Local Signing`（`scripts/setup-signing.sh` 生成，私钥只进钥匙串不入仓库），身份变成「bundle id + 证书指纹」，跨构建恒定，授权一次后不再失效。

TCC 权限还绑定 App 路径，所以固定安装到 `/Applications`，不要从 `build/` 等临时目录运行。切换签名身份或路径后需重新授权一次：在系统设置里删掉旧条目，或终端执行 `tccutil reset Accessibility com.example.mactoolkit.app` 后重新勾选。

自签名只解决本地权限持久化，不能消除 Gatekeeper 警告；正式发布用 Developer ID + 公证。

## 权限与隐私

- 需要辅助功能权限：#02 复位、#01 自适应居中、#03 亮度控制（亮度键）、#05 退出锁（拦截 ⌘Q）、#04 音量控制（音量键）。#08 推出键锁屏的监听不需要辅助功能；仅当系统锁屏 API 不可用、回退到 ⌘⌃Q 时才需要。
- #03 的家庭灯跟随不需要辅助功能，也不申请 HomeKit 权限：它调用系统「快捷指令」读取灯的亮度，首次运行对应快捷指令时按系统提示允许即可。
- #07 Safari 扩展已内嵌在工具箱里，需在 Safari 设置中启用一次（首次勾「允许未签名扩展」）；#06 PDF 宽度对齐用原生 PDFKit 实现，已编译进 App，**无需 Python / PyMuPDF 等任何外部依赖**。
- 所有模块默认不联网、不上传数据；偏好只存本机 `UserDefaults`。各模块隐私说明见其 README。

## 开源前须知

- 对外链接、组织名、邮箱均为占位符（`your-org`、`opensource@example.com`），发布前替换，详见 `AGENT.md`。
- `scripts/setup-signing.sh` 生成的私钥只存本机钥匙串，禁止提交；`build/.generated/` 为构建产物，已忽略。
- 本仓库是脱敏后的全新历史。

## 许可证

[MIT](LICENSE) © MacToolkit Contributors
