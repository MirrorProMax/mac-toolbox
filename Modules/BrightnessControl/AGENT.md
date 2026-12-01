# AGENT.md — #03 亮度控制模块

本文件是 `Modules/BrightnessControl/` 的模块级协作约定。改本模块或与其共用的 DDC/按键引擎前先读完，并对照 `Modules/Core/AGENT.md` 与 `Modules/VolumeControl/AGENT.md`。

## 1. 身份与接入

- `manifest.json`：`code = "03"`、`name = "亮度控制"`、`symbol = "sun.max"`、`kind = "feature"`、`moduleClass = "BrightnessModule"`。
- 源文件白名单：`BrightnessModule.swift`（模块类 + 私有设置面板）与 `HomeLightFollow.swift`（家庭灯亮度跟随服务）。**DDC/按键/档位引擎在 `Modules/Core/`**。
- 模块类 `BrightnessModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：`MenuSpec` 闭包内取 `MediaLevelService.shared`，显示 `亮度控制 v1.0`、目标显示器（光标所在屏名称）、`brightnessSummary()`；**若 `brightnessOn == false`，追加「当前已关闭，去设置里开启」并提前 return**（不显示操作项）；否则给「亮度 +1 档 / -1 档」两个动作。每次打开菜单重建，读到最新状态。
  - `settingsSpec`：`AnyView(BrightnessSettings())`。
  - `lifecycleSpec`：`start:` 先 `MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: false)`，再 `HomeLightFollowService.shared.start()`；`stop:` 反序停两者。两个服务互不依赖，跟随是否运行只看自己的开关。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。

## 2. 设置面板（`BrightnessSettings.swift`，在 BrightnessModule.swift 内）

- `Toggle("启用亮度控制")` 绑定 `Preferences.brightnessEnabledKey`（默认 `true`），`onChange` **必须调 `Preferences.setBrightnessEnabled(value)`**——单独改 `@AppStorage` 不会发 `.toolboxBrightnessDidChange`，运行中的 service 不会重配置。
- `GroupBox("快捷操作")`：`亮度 +1 / 亮度 -1` 按钮直接调 `MediaLevelService.shared.brightnessUp/Down`（**不检查 `brightnessOn`**，即使开关关闭按钮仍可跳档；菜单则隐藏操作项，这是有意的差异）。
- `GroupBox("亮度变化")`：
  - `平滑变化` Toggle → `smoothAnimationKey`（默认 `true`），**与 #01 窗口动画共用**，帮助文字已注明。
  - 开启时 `NumberRow("动画时长", unit:"毫秒", fieldWidth:70)` → `animationDurationKey`（默认 200，范围 16~60000，越界回落 200）。
- `GroupBox("家庭灯亮度跟随")`：开关绑定 `homeLightFollowEnabledKey`（默认 **关闭**，需先配置快捷指令），`onChange` 必须走 `Preferences.setHomeLightFollowEnabled` 发 `.toolboxHomeLightFollowDidChange`。快捷指令选择器是 `SearchableShortcutPicker`：按钮弹出搜索框 + 过滤列表，列表按 `localizedStandardCompare` 名称自然排序，支持中英文/子串不区分大小写搜索，选中即写偏好并发通知；旁边「刷新」重新跑 `shortcuts list`。其余为目标显示器下拉（空 = 光标所在）、灯最暗/最亮（默认 30/100）、显示器最暗/最亮（默认 0/100）、读取间隔（默认 1500ms）、状态文本与「立即应用」按钮。`.onAppear` 刷新快捷指令与显示器列表（命令行 swiftc 下不用 `@State`，状态放 `HomeLightFollowService` 的 `@Published`）。
- `PermissionStatusView()`：显示辅助功能授权状态。

## 3. 核心算法（在 `Modules/Core/`，本模块只负责开关与 UI）

- **DDC/CI**：`DDCController` 通过 IOAVService I2C 读写外接显示器 VCP `0x10`（亮度）。排除内建屏，按 EDID vendor+serial 配对；`stableKey = "%04X-%08X"`。内建屏/不支持 DDC 的显示器调节无效——这是限制，不是 bug。
- **16 档模型**：`NativeLevel.brightness`，`levelCount=16`，0=全灭、默认 8；档位→DDC 值：0→0，1~15 取区间中点，16→满值。`syncFromDisplay` 用 DDC 实际值反推档位校准，档位按 stableKey 持久化（`NativeLevel.brightness.<stableKey>`）。
- **平滑渐变**：仅 `channel == .brightness && Preferences.smoothAnimation` 时启用。20ms `DispatchSourceTimer`，`duration = max(0.016, animationDurationMs/1000)`，`eased = smootherstep(t)=t³(t(6t-15)+10)`（首尾速度为 0，与 #01 窗口动画相同）。`animationID` 代际检查让连发时**新目标从当前实际写入值 `animatedValues[key]` 续接、旧回调自退**，避免跳回起点；只在值变化时写 `writeVCPOnly`。关闭平滑则瞬时写。
- **按键手感**：`LevelKeyEngine.brightness` 单击立即 ±1，连发间隔 140ms→50ms 递减，按下瞬间锁定目标显示器（按住期间移动光标不跳屏），到顶/到底停写。
- **按键来源**：Apple 键盘走 `KeyMonitor`（CGEventTap，keycode 144/145）；K380 等走 `HIDKeyMonitor`（usage 0x6F/0x70，HID 事件不产生 CGEvent，无需吞）。两条通道都由 `enabledChannels` 放行。

## 3A. 家庭灯亮度跟随（`HomeLightFollow.swift`）

**平台限制（不要试图绕开）**：macOS 普通 AppKit App 不能直接访问 HomeKit —— HomeKit 只在 Mac Catalyst 上提供，且 `com.apple.developer.homekit` 是受限 entitlement，需要 Apple 开发者签名 + 描述文件。本仓库是自签名命令行构建的菜单栏 App，带上该 entitlement 会启动失败（与 Safari 的 web-extension entitlement 同理）。`/System/Library/Frameworks/HomeKit.framework` 在本机只是空壳（仅 PlugIns 目录），CommandLineTools SDK 里没有头文件。

**采用的桥**：系统自带「快捷指令」。
- 用户建一条指令：内置动作「获取家庭状态 / Get the state of Home」（`is.workflow.actions.homeaccessory`）→ 配件选目标灯（灯组选其中一盏）→ 状态选「亮度」，并把结果作为指令输出（0~100 的数字）。
- 服务用 `/usr/bin/shortcuts run <名称>` 读取输出；`shortcuts list` 给设置面板下拉。
- **只从灯读、不回写灯**，不存在灯 ↔ 显示器反馈回路。

**实现要点**：
- 单例 `HomeLightFollowService: ObservableObject`，`@Published` 有 `statusText / lastLampBrightness / shortcutNames / displays`，另有 `shortcutPickerQuery / shortcutPickerPresented` 供搜索弹层使用（必须放单例里：状态每秒刷新会重建设置面板 View，局部状态会丢）。`shortcutNames` 在 `refreshShortcutNames()` 里已按 `localizedStandardCompare` 排序，UI 侧再排一次保险。后台串行 `queue` + `DispatchSourceTimer`，默认 1500ms（300~10000）。
- `start/stop` 注册/注销 `.toolboxHomeLightFollowDidChange` 与 `.toolboxBrightnessDidChange`；`reconfigureLocked()` 每次重建定时器并立即 `pollLocked()`。**每个轮询周期都重新读 Preferences**，所以区间/显示器/指令名改动无需额外通知；开关改动必须发通知以便立即停表。
- `pollLocked()` 用 `busy` 防重入；`runProcess` 必须先 `readDataToEndOfFile()` 再 `waitUntilExit()`，否则管道写满会死锁。
- `firstPercent`：优先取带 `%` 的数字，其次取第一个 0~100 整数；避免灯名带数字（如「落地灯组2 80%」）时取错。输出解析失败（如「此快捷指令需要解锁Mac。」）只更新状态，不改亮度。
- 映射：`clamp(灯, lampMin...lampMax)` 后线性映射到 `displayMin...displayMax`，再 clamp 到 0~100；灯值未变化时跳过写 DDC，避免抖动。
- 目标显示器：偏好 `homeLightDisplayKey` 存 `stableKey`，空则用 `DisplayResolver.target()`（光标所在，与亮度键一致）。
- 写入走 `NativeLevel.brightness.setPercent(_:on:)`（Core 新增），与 `setLevel` 共用 `writeValue` 路径，因此平滑动画代际保护、`animatedValues` 续接都生效；百分比不量化成 16 档，灯连续变化时显示器也连续跟随。
- 状态同时写 `/tmp/mactoolkit_homelight_status.txt`，便于命令行排障；用户态改开关后定时器会停。

## 4. 双通道隔离（与 #07 的关系，最关键）

- `MediaLevelService.start(brightnessAvailable:, volumeAvailable:)` 用 `||` 取并集；`reconfigure()` 算 `brightnessOn = brightnessAvailable && Preferences.brightnessEnabled`、`volumeOn = volumeAvailable && Preferences.volumeEnabled`，生成 `Set<LevelChannel>` 同时赋给两个 monitor；未启用的通道事件放行给系统。
- 本模块 `start(true, false)`（只登记亮度）；#07 `start(false, true)`；都打包则取并集。任一开关切换由对应通知触发 `reconfigure()`，**即时生效、无需重启**。
- **只打包 #03**（`--modules 03`）时：音量/静音键放行给系统，`AudioMonitor`（HomePod）不启动，#07 菜单和设置不存在。
- **不要**把服务简化成单一「媒体总开关」或无条件 start；`stop()` 不清 available 标志，依赖生命周期语义。

## 5. 可观测输出与验证

- 菜单信息行：目标显示器、`brightnessSummary()`（如 `亮度 8/16` 或 `亮度 无外接显示器`）。
- 状态文件 `/tmp/mactoolkit_media_status.txt`：每 2 秒刷新（`app / accessibility / eventTap / brightnessEnabled / volumeEnabled / targetDisplay / output / steps=...`）。
- 跟随状态文件 `/tmp/mactoolkit_homelight_status.txt`：每次状态变化覆盖写入，例如「灯 65% → 显示器 50% · 12:30:05」「读取失败：Error: 此快捷指令需要解锁Mac。」。
- HID 日志 `/tmp/media_assistant_hid_events.log`：原始 usage 与跳档时刻，超 256KB 自动清。
- 验证：`./build.sh --modules 03`、`--modules 03,07`、`--modules all` 0 error/0 warning；外接屏上按亮度键平滑渐变（连发时新目标接管不跳回）、关闭开关后按键放行系统、单独打包 03 时音量键归系统。

## 6. 权限与踩坑

- 需要辅助功能（CGEventTap `.defaultTap`）；签名必须稳定（固定自签名 `MacToolkit Local Signing`），路径固定 `/Applications/Mac 工具箱.app`，否则 TCC 静默失效反复弹框。
- 权限绑定签名身份与路径，失效时 `tccutil reset Accessibility com.example.mactoolkit.app` 后重勾。
- DDC 私有 `@_silgen_name` 符号随 macOS 版本有风险；多屏 EDID 匹配失败会兜底，排障看菜单目标显示器与状态文件 `targetDisplay`。
- 音量在任何情况下都不做渐变（瞬时写），不要把音量接进 `smoothAnimation` 路径。
- 跟随功能**不需要辅助功能权限**（不监听按键），但需要「快捷指令」能运行对应用户指令；Mac 锁屏时 `shortcuts run` 会报「此快捷指令需要解锁Mac」，属正常现象，状态栏会显示错误、不会误改亮度。首次运行快捷指令可能弹系统授权，按提示允许即可。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
