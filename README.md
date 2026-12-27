# Mac 工具箱 · MacToolbox

一个 macOS 菜单栏 App，用**模块化架构**把多个小工具聚合成同一 App 的多套功能。菜单栏常驻「工具箱」图标（左键打开设置窗口，右键弹出功能菜单）；模块可声明「独立图标」能力，开启时由宿主额外生成图标（如 #01-2 复位窗口、#07 四个圆环）。全部图标装在**同一个 NSStatusItem 的复合视图**里，系统只看到一个图标，⌘ 拖动必然整组移动，其它 App 的图标不会插进中间。

子项顺序（从左到右）为**按模块编号升序，工具箱恒最右**（当前即窗口复位 → CPU → GPU → RAM → TMP → 工具箱）。`StatusItemManager` 只建一个 `NSStatusItem`（`autosaveName = com.example.mactoolbox.statusitem.group`），由 `MenuBarGroupView` 按模块编号展平渲染——**改模块编号时顺序自动跟随，无需改调度代码**。各子项仍保留独立显隐、左键功能与右键设置，但不再能各自 ⌘ 拖动排序。

> 所有模块均已脱敏：不含个人姓名、私人仓库地址、本机路径、设备标识或凭据。

## 架构：宿主 + 可插拔模块

```
App/                  宿主层（稳定，新增功能时无需改动）
  ToolboxModule.swift     能力定义 ModuleCapabilities + 模块协议 + 注册表
  StatusItemManager.swift 独立菜单栏图标的统一创建 / 移除
  MenuBarController.swift 主菜单：消费 .menu 能力
  ToolboxSettingsView.swift 设置窗口：App 通用项 + 消费 .settings / .browserExtension
  ToolboxGeneralSettingsView.swift App 级设置面板（开机启动等）
  LoginItemManager.swift   App 级登录项（SMAppService）
  DropCollectorPanel.swift 拖放文件收集容器
  MenuBarController.swift 内含 DragSessionWatcher：全局感知文件拖拽
  FileFeature.swift       文件功能协议；消费 .fileHandling
  build/.generated/GeneratedModules.swift  构建期生成（不入库）

Modules/              功能模块，每个目录自带 manifest.json
  Core/                公共基础（配置、窗口操作、忽略列表、通知、设置公共 UI、DDC/按键/音频/MQTT 共享引擎），始终编译
  WindowManagement/    #01 窗口管理（#01-1 自适应居中 + #01-2 复位窗口，含独立复位图标）
  DisplayManagement/   #02 显示器管理（#02-1 亮度 + #02-2 音量 + #02-3 接入 Home Assistant + #02-4 解锁自动 Sidecar）
  MacExitLock/         #03 退出锁
  PDFWidthAligner/     #04 PDF 宽度对齐
  SafariImageSaver/    #05 Safari 图片保存
  EjectLock/           #06 推出键自定义
  SystemMonitor/       #07 系统监控（#07-1 CPU / #07-2 GPU / #07-3 内存压力 / #07-4 芯片温度，四个动态圆环图标）
  WebDAVService/       #08 网页文件服务（HTTPS + 账号密码，Safari 浏览 / 上传 / 下载）
  SteamEnhancer/       #09 Steam增强（#09-1 失焦自动最小化）
```

**核心机制**：`build.sh` 扫描各模块的 `manifest.json`，把选中模块的源码交给编译器，并生成 `GeneratedModules.swift` 注册表。App 宿主只认识 `ToolboxModule` 协议声明的能力，不 import、不硬编码任何具体模块。因此：

- **打包时选模块**：`./build.sh --modules 01,03` 就得到只含窗口管理与退出锁的 App。
- **新增功能 = 加模块**：建一个 `Modules/<名字>/`，写 `manifest.json`，让模块类声明能力与实现入口，App 层代码零改动。
- **共用代码放 Core**：配置、忽略列表、窗口操作工具、以及 DDC/CI 显示控制、按键引擎、音频监听、MQTT 客户端都在 `Modules/Core/`，任何编号组合都能独立编译。#02-1 与 #02-2 共用这套引擎，但各自有独立开关、菜单和设置，未启用的那一路按键放行给系统。

## 能力体系：模块如何参与 App

`App/ToolboxModule.swift` 定义 `ModuleCapabilities`，宿主的每个通道只消费自己负责的能力：

| 能力 | 模块提供 | 宿主消费方 | 效果 |
| --- | --- | --- | --- |
| `.menu` | `MenuSpec` | `MenuBarController` | 工具箱菜单出现带编号的功能项 |
| `.settings` | `SettingsSpec` | `ToolboxSettingsView` | 设置窗口左侧出现该编号，右侧显示模块面板 |
| `.fileHandling` | `FileHandlingSpec` | `FileFeatureRegistry` / 拖放容器 | 拖动文件时图标下方自动展开接收区域（开关在 App 层「文件投放区」，也可点菜单对应编号展开），松手后可选为处理方式 |
| `.statusItem` | `StatusItemSpec` | `StatusItemManager` | 开关开启时额外生成一个独立菜单栏图标 |
| `.browserExtension` | `BrowserExtensionSpec` | `BrowserExtensionPane` | 构建时把 `.appex` 内嵌进工具箱，设置窗口显示启用引导 |
| `.lifecycle` | `LifecycleSpec` | `ToolboxAppDelegate` | App 启动 / 退出时执行模块动作 |

**复合模块**只需声明多项能力。#01 窗口管理就是例子：`.menu + .settings + .lifecycle + .statusItem`。若某个模块想同时拥有独立图标和文件处理，再补一个 `.fileHandling` 并在 `FileHandlingSpec` 里给出功能实例即可，宿主侧不用改一行。

三种形态的现成范例：

- **#04 PDF 宽度对齐**：`.fileHandling` —— 接收文件并处理（接收区域开关归 App 层）。
- **#01 窗口管理**：`.menu + .settings + .lifecycle + .statusItem` —— 菜单里是 #01-1/#01-2 两个开关，菜单栏上是独立复位按钮（复合）。
- **#07 系统监控**：`.settings + .statusItem + .lifecycle` —— 一个模块声明四个动态图标（`statusItemSpecs` + `imageProvider`），由宿主定时器统一刷新。
- **#05 Safari 图片保存**：`.browserExtension` —— 扩展随工具箱一起构建并内嵌（`Contents/PlugIns/`），装一次 App 即可在 Safari 启用，宿主统一渲染引导。

## 功能编号

编号写在各模块的 `manifest.json` 和模块类里，菜单与设置窗口统一显示；一个主编号对应一个可独立打包的模块：

| 编号 | 功能 | 模块目录 |
| --- | --- | --- |
| #01 | 窗口管理 | `Modules/WindowManagement` |
| #02 | 显示器管理 | `Modules/DisplayManagement` |
| #03 | 退出锁 | `Modules/MacExitLock` |
| #04 | PDF 宽度对齐 | `Modules/PDFWidthAligner` |
| #05 | Safari 图片保存 | `Modules/SafariImageSaver` |
| #06 | 推出键自定义 | `Modules/EjectLock` |
| #07 | 系统监控 | `Modules/SystemMonitor` |
| #08 | 网页文件服务 | `Modules/WebDAVService` |
| #09 | Steam增强 | `Modules/SteamEnhancer` |

**子功能编号**：模块内并列的独立功能用 `#主-子` 标注。编号用于源码 / 文档 / 沟通，并在设置面板里以带编号的标签页或 GroupBox 呈现；不影响 `code` / 排序 / 偏好键。当前：

| 编号 | 子功能 | 所属模块 |
| --- | --- | --- |
| #01-1 | 自适应居中 | `Modules/WindowManagement` |
| #01-2 | 复位窗口 | `Modules/WindowManagement` |
| #02-1 | 亮度控制 | `Modules/DisplayManagement` |
| #02-2 | 音量控制 | `Modules/DisplayManagement` |
| #02-3 | 接入 Home Assistant | `Modules/DisplayManagement` |
| #02-4 | 解锁自动 Sidecar | `Modules/DisplayManagement` |
| #07-1 | CPU 占用率 | `Modules/SystemMonitor` |
| #07-2 | GPU 占用率 | `Modules/SystemMonitor` |
| #07-3 | 内存压力 | `Modules/SystemMonitor` |
| #07-4 | 芯片温度 | `Modules/SystemMonitor` |
| #09-1 | 失焦自动最小化 | `Modules/SteamEnhancer` |

新增子功能时沿用同一规则：主编号是模块，子编号从 1 起按顺序排，菜单里各自成段、设置面板里作为带编号的 GroupBox 或标签页。

#01 菜单里「自适应居中」「复位窗口」各带独立开关：复位窗口的开关控制菜单栏上那个独立的复位按钮是否显示——复位动作本身就在菜单栏上完成，菜单里不重复放按钮；自适应居中开关只控制后台监听。两处开关与设置标签页里的 Toggle 同步。手动点复位按钮时小窗口也照常复位（不受「忽略复位的窗口面积」限制，该阈值只约束自动对齐）；显式标为「忽略」的 App 与桌面大小的窗口仍跳过。

#02 各子功能共用同一个模块编号：#02-1 管亮度键接管与平滑渐变，#02-2 管音量 / 静音键，#02-3 是 MQTT 桥总开关，#02-4 管解锁自动 Sidecar。关掉其中一个不影响另一个；未启用的按键通道放行给系统。设置窗口用四个标签页分别呈现亮度、音量、接入 Home Assistant 和 Sidecar。（2026-12-07 编号重排：家庭灯移除后页签连续化，HA/Sidecar 前移为 3/4，子编号与页签一一对应；同日 HomePod 自动切回整体移除。）

**#02-3 接入 Home Assistant**：通过 MQTT 把当前外接显示器接入 Home Assistant，经 HA 的「HomeKit Bridge」集成进入 Apple 家庭 App / Siri。MQTT Discovery 自动注册两个实体：亮度（DDC 0x10）与音量（DDC 0x62），家庭 App 里均为滑条。HA 的 number 域进不了 HomeKit 桥，light 亮度滑条是唯一滑条形态。**睡眠/唤醒并入亮度滑条**：调到 0 = 显示器息屏，从 0 调到 1~100 = 唤醒一次（向 Mac 注入用户活动，显示器跟着点亮）并写入亮度，非零之间调整 = 只调光。DDC 电源码 0xD6 不可靠（息屏后停止应答），不作唤醒通道。桥运行时可挂「阻止 Mac 睡眠」断言，息屏期间命令仍能送达。MQTT 客户端为自研实现（QoS 0、自动重连、keepalive），保持零第三方依赖。设置里填 **MQTT broker 地址与端口 1883**（8123 是 HA 网页端口）+ broker 账号，HA 侧装 Mosquitto broker + HomeKit Bridge（勾选 light 域）即可用。

**双向同步**：不仅家庭 App 能控制显示器，用键盘改显示器亮度 / 音量时也会回传到 HA，家庭 App 的滑条跟着变。上报用实际 DDC 值换算的百分比（不是 16 档档位），只在亮度平滑收敛后发一次、200ms 防抖 + 值去重，空闲零开销、按住键连发不刷屏。

**统一目标值层**：家庭 App 与键盘都在**目标值层**互动——桥只把 HA 百分比按映射换算后交给 `NativeLevel` 写目标，实际值的 DDC 写入只有 `NativeLevel` 一个追赶器一条链路。所以不存在「两套追赶器抢 DDC」，也**不需要任何优先权 / 保护机制**：谁后写谁生效，迟到的写入覆盖先写的一律接受。桥原先自建的 `BrightnessChaser` 与配套的 `adoptExternalWrite`、用户接管通知已全部删除。

**#02 只管非 Apple 的外接显示器**：内建屏、iPad Sidecar（随航 / 连续互通）、Apple 外接屏（Studio Display 等）由 macOS 原生接管——判定集中在 `DisplayDevice.isManagedByToolbox`（外接 + EDID 厂商号 ≠ `0x0610`）。光标落在这些屏上时按键直接放行给系统（系统自己调亮度、自己出 OSD），家庭 App 也伸不进去；CoreDisplay 软件调光后端已随这条边界一起删除。

#06 推出键自定义：外接键盘（如罗技 K380）的推出 / Eject 键可配两种互斥动作——**长按锁定**（默认 500 毫秒）或**单击切换 Siri**（面板显示则关、隐藏则开，只针对 Siri）。两种模式共用 200~10000 毫秒的时长阈值：锁屏模式下是触发时长，单击模式下是「短按」上限，按到阈值再松手不触发；按住不放只判定一次。自带独立 HID 监听，`--modules 06` 单独打包即可使用。锁屏优先调用 `login.framework` 的 `SACLockScreenImmediate`（动态查找，缺失回退 ⌘⌃Q，回退需辅助功能）。

**#07 系统监控**：菜单栏四个圆环分别显示 CPU 占用率、GPU 占用率、内存压力和芯片温度，默认全开、各有独立开关；设置里四个选项卡对应 #07-1~#07-4，右键图标直接打开对应页。四个圆环通过 `statusItemSpecs` 的 `imageProvider` 绘制，与工具箱其余图标同在一个 NSStatusItem 复合视图中，只能整组拖动；开关与 GPU 平均次数读写 `UserDefaults`。圆环只在采样值变化超过阈值时锁定目标、做 0.5 秒短动画（10fps × 5 帧，静止时零重绘），四项每 5 秒轮询一次，GPU 取最近 3 次平均（约 15 秒，次数可在设置页改成 1–10 次），温度在后台队列采样；温度图标为双环——上层彩色平均温、底层中性色最高温。左键圆环看排行（CPU / 内存 / 能耗影响，每 5 秒刷新），GPU 看 2.5 分钟趋势；点外部自动关；右键进 #07 设置。详细约定见 `Modules/SystemMonitor/AGENT.md`。

**#09 Steam增强**：#09-1 开启后，Steam 主界面一旦失焦即自动最小化（台前调度下缩到左边），默认关闭。主窗口归属 accessory 进程 `com.valvesoftware.steam.helper`，不响应标准 AX 最小化，因此先试 AX 再兜底临时激活投递 ⌘M 并恢复原前台；需要辅助功能授权，不联网。详见 `Modules/SteamEnhancer/AGENT.md`。

**设置分层**：设置窗口左侧第一项是「App 应用设置」，只放整个应用级别的项目（当前为开机自动启动，状态直接读系统登录项）。编号 #01~#09 的面板只放各自模块的「是否启用」开关与业务参数（#01 / #02 / #07 内部都用标签页分子功能）。新增模块时，App 层设置无需新增任何项目。

**平滑变化**：#01-2 窗口动画与 #02-1 亮度渐变共用 `smoothAnimation` 开关（默认开启）。两者都是「目标 / 实际」分离的追赶模型：触发时只定义目标，独立 chaser 把实际值推进到目标后即停止、不占后台。
- **#01-2 窗口**：设置项「每帧步长」（`animationStepPt`，默认 100pt，范围 0~100，**0 = 不做过渡（瞬移）**）。**全项目长度单位统一为 pt**（逻辑点，Retina 屏 1pt = 2×2 px；AX / CGWindow / CGRect 报的都已是 pt）。size 每帧推进步长（宽度总变化 = 步长），position 每帧至多 2×步长（平移段提速）——远端全速巡航，接近目标后按剩余距离比例减速（缓出曲线，柔和着陆）。与屏幕刷新率无关（写频上限 60Hz）。持久层键名仍沿用历史的 `animationStepPx`（改字符串会让用户已存设置丢失）。
- **#01-1 自适应居中**：切换窗口 / 跨屏 / 磁吸吸附时的居中也是「瞬间设目标 + 平滑对齐」——独立步长 `adaptiveCenterStepPt`（默认 **100pt**，范围 0~1000，0 = 瞬移）；拖动窗口时的跟手补偿仍是瞬移。与 #01-2 的步长参数完全独立。
- **#02-1 亮度**：每按一次键推进一个步幅 `brightnessStepPercent`（**默认 5%**，范围 1~50，设置页「每次调整幅度」）；实际值由常驻计时器每 `chaseStepIntervalMs`（默认 30ms）向目标移动 1% 满量程、追上即停。步进以**目标值**累加，连发时每按一次都真实推进一个步幅，不会被平滑追赶拖成匀速滑动。无时长设置（亮度面板的「动画时长」已移除）。
- 音量仍是瞬时写入，步幅 `volumeStepPercent`（**默认 4%**，范围 1~50）。

## 构建与打包

要求 macOS 14.0+（#01-2 的窗口平滑动画使用与屏幕刷新同步的 `CADisplayLink`）。

```bash
git clone https://github.com/MirrorProMax/mac-toolbox.git
cd mac-toolbox

./build.sh                          # 全部模块，安装到 /Applications/Mac 工具箱.app 并自动启动
./build.sh --modules 01,02,06       # 只打包指定模块
./build.sh --no-launch              # 只构建安装，不自动启动
./build.sh --modules all --universal # 全部模块 + arm64/x86_64 双架构
SIGN_IDENTITY="..." ./build.sh      # 指定 Developer ID 证书
```

构建自动：解析清单 → 收集模块源码 → 生成注册表 → `swiftc` 编译 → 用固定证书签名 → 安装到「应用程序」（先退出旧实例再替换）→ 自动启动并确认进程存活。打包含 `#05` 时，脚本额外把 Safari 扩展编成 `.appex` 内嵌到 `Contents/PlugIns/`——**扩展随工具箱一起装，不再需要单独构建 OptionClickSaver.app**。扩展用 ad-hoc 签名，首次需在 Safari 开发者设置里勾「允许未签名扩展」。宿主图标随构建一起拷入 `Contents/Resources/AppIcon.icns`。

### 应用图标

图标源文件是矢量图 `Resources/AppIcon.svg`（蓝色圆角背板 + 工具箱造型）。改图后重新生成 `.icns` 再构建：

```bash
./scripts/make_icon.sh   # NSImage 矢量渲染 10 档尺寸 → iconutil 打包成 Resources/AppIcon.icns
./build.sh               # 拷贝图标并写入 Info.plist 的 CFBundleIconFile
```

生成脚本只依赖 macOS 自带的 `swiftc` / `iconutil`，无第三方依赖；`AppIcon.icns` 入库，clone 后直接 `./build.sh` 就有图标。

### 分发定制版

把「App 宿主（`App/` + `build.sh` + `scripts/`）+ 你需要的模块目录 + `Modules/Core/`」发给对方，对方执行 `./build.sh --modules 01,03` 即可生成只含这些功能的 App。`--modules` 接受任意有效编号组合（如只打包 `01` 得到「窗口管理 + 独立图标」复合形态；只打包 `05` 得到一个内嵌 Safari 扩展的纯容器 App）。Core 是公共基础，脚本始终自动包含，不需要写在 `--modules` 里。

### 代码签名与权限持久化（重要）

macOS 把「辅助功能」等 TCC 权限绑定在 App 的**代码签名身份**上：

- ad-hoc 签名（`codesign -s -`）的身份是二进制哈希，每次编译都变 → 权限静默失效、反复弹授权框（系统设置里开关还亮着，App 内却显示未授权）。
- 本项目 `build.sh` 优先用本机固定自签名证书 `MacToolbox Local Signing`（`scripts/setup-signing.sh` 生成，私钥只进钥匙串不入仓库），身份变成「bundle id + 证书指纹」，跨构建恒定，授权一次后不再失效。

TCC 权限还绑定 App 路径，所以固定安装到 `/Applications`，不要从 `build/` 等临时目录运行。切换签名身份或路径后需重新授权一次：在系统设置里删掉旧条目，或终端执行 `tccutil reset Accessibility com.example.mactoolbox.app` 后重新勾选。

自签名只解决本地权限持久化，不能消除 Gatekeeper 警告；正式发布用 Developer ID + 公证。

## 权限与隐私

- 需要辅助功能权限：#01-1 自适应居中、#01-2 复位、#02-1 亮度控制（亮度键）、#02-2 音量控制（音量键）、#03 退出锁（拦截 ⌘Q）。#06 推出键自定义的监听不需要辅助功能；仅当系统锁屏 API 不可用、回退到 ⌘⌃Q 时才需要。
- #05 Safari 扩展已内嵌在工具箱里，需在 Safari 设置中启用一次（首次勾「允许未签名扩展」）；#04 PDF 宽度对齐用原生 PDFKit 实现，已编译进 App，**无需 Python / PyMuPDF 等任何外部依赖**。
- 除 #02-3 会连接局域网内用户自配的 MQTT broker 外，其余模块默认不联网、不上传数据；偏好只存本机 `UserDefaults`。各模块隐私说明见其 README。

## 开源前须知

- 仓库地址已指向 `https://github.com/MirrorProMax/mac-toolbox`；作者署名 `MacToolbox Contributors` 与联系邮箱 `opensource@example.com` 仍为占位符，详见 `AGENT.md`。
- `scripts/setup-signing.sh` 生成的私钥只存本机钥匙串，禁止提交；`build/.generated/` 为构建产物，已忽略。
- 本仓库是脱敏后的全新历史。

## 许可证

[MIT](LICENSE) © MacToolbox Contributors
