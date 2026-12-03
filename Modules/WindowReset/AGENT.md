# AGENT.md — #02 复位窗口模块

本文件是 `Modules/WindowReset/` 的模块级协作约定。修改本模块或与之联动的窗口逻辑前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "02"`、`name = "复位窗口"`、`symbol = "macwindow"`、`kind = "feature"`、`moduleClass = "WindowResetModule"`。
- 参与编译的源文件（即 `sources` 白名单）：`WindowResetModule.swift`、`WindowResetSettings.swift`。新增文件必须同步登记到 `manifest.json`。
- 模块类 `WindowResetModule`：
  - `code = "02"`、`name = "复位窗口"`、`symbolName = "macwindow"`。
  - `capabilities = [.menu, .settings, .statusItem]`——**复合模块**：菜单 + 设置 + 独立菜单栏图标。
  - 三个 spec 都显式标注可选类型（`: MenuSpec?` / `: SettingsSpec?` / `: StatusItemSpec?`）。若写成非可选推断值，会静默落到协议扩展默认 `nil`，菜单/设置/图标全部消失且无编译错误（根 `AGENT.md` 第 12 行）。

## 2. 关键交互约定（最容易被改错的地方）

- **下拉菜单里的 `#02` 是「开关」，不是复位动作本身。** 用 Core 的 `NSMenuItem.toggle(_:isOn:target:action:toolTip:)` 构造：勾选走 `item.state`（显示在菜单最左侧，与 #01 统一），点它只切换 `Preferences.setWindowReset`，标题在「复位窗口：已开启/已关闭」间变化，tooltip 写明「开关：控制菜单栏上『复位窗口』按钮的显示」。**禁止在标题里手打 `✓`**。
- **复位动作由菜单栏上独立的 `macwindow` 小图标承担**——点击执行 `WindowManager.adjustCurrentWindow()`。图标位于工具箱主图标左边，由宿主 `StatusItemManager` 统一创建/移除。
- 菜单项用 `lazy var menuSpec` + `[weak self]` 保证每次打开菜单重建、读到最新状态。
- 独立图标的显隐由 `StatusItemSpec` 声明式驱动，模块内不要自己 new `NSStatusItem`：
  - `symbolName = "macwindow"`、`enabledKey = Preferences.windowResetKey`、`enabledDefault = Preferences.windowResetDefault`、`changeNotification = .toolboxWindowResetDidChange`、`onClick = { WindowManager.adjustCurrentWindow() }`。
- **不要**在菜单里再加一个「复位」按钮，也不要把图标换成别的符号；这两个是反复纠正过的点。

## 3. 设置面板（`WindowResetSettings.swift`）

只放本功能相关项，`Form` + `.formStyle(.grouped)`，`@AppStorage` 直接绑定对应键：

| 分组 | 项目 | 键 / 默认值 | 说明 |
| --- | --- | --- | --- |
| 开关 | 复位窗口 Toggle | `windowResetKey` / `true` | 关闭时菜单栏独立图标隐藏 |
| 复位规则 | 忽略复位的窗口面积 | `ignoreResetAreaKey` / `240000` | 小于此面积不复位；0 = 不限制；单位 pt² |
| 复位规则 | 忽略的 App | 共享 `IgnoredAppsSection(feature: .reset)` | 列表中的 App 不复位；优先于面积规则 |
| 窗口布局 | 竖屏自适应 | `portraitAdaptiveKey` / `false` | 高>宽时宽度取屏宽、左右不预留，下方两项失效 |
| 窗口布局 | 窄窗口模式 | `narrowWidthSourceKey` / 0 | 0=屏幕宽度的一半，1=屏幕高度 |
| 窗口布局 | 最小宽度 | `minimumWidthKey` / `1710` | 宽模式宽度下限，优先级高于左右预留 |
| 台前调度 | 台前调度检测 | `stageManagerDetectKey` / `true` | 开：系统台前调度开启时左右预留 |
| 台前调度 | 左右预留 | `marginKey` / `245` | 宽模式左右各预留该值 |
| 窗口动画 | 平滑变化 | `smoothAnimationKey` / `true` | 与 #03 亮度渐变**共用开关**；窗口移动/拉伸逐帧平滑完成 |
| 窗口动画 | 每帧步长 | `animationStepPxKey` / `100`px | 范围 0~100（**0 = 瞬移**）；size 每帧推进 N 像素（宽度总变化 = N），position 每帧至多 2×N（平移段提速，试验参数）——远端全速巡航，近端按剩余距离减速缓出着陆 |

- 所有数值输入走 Core 的 `integerFormatter(min:max:)` + `NumberRow`；单位说明用 `settingsUnitNote`。
- `smoothAnimation` 是与 #03 共享的偏好（改键名/默认值会同时影响两处）；**`animationStepPx` 仅 #02 用**，#03 亮度按 DDC 单位追赶、无时长/步长设置。
- 2026-12-02：删除了原「动画时长 `animationDurationKey`」（时间插值模型遗留，#03 面板该项也是无效控件、一并移除）。动画改为固定像素步长模型，见 Core/AGENT.md。

## 4. 核心逻辑（在 Core，不在本模块）

本模块是薄壳，真正实现都在 `Modules/Core/WindowManager.swift`：

- `adjustCurrentWindow()`：取焦点窗口 → 按 `Preferences.windowMode(for: bundleID)` 的记忆模式算 `targetFrame` → 应用布局（写 AX 位置/尺寸），含台前调度预留、最小宽度保底、竖屏自适应。
- 记忆模式：`Preferences.windowMode` / `effectiveFrame`（键 `windowMode.<bundleID>` / `effectiveFrame.<mode>.<bundleID>`，rawValue 是持久化契约不可改）。
- 例外判定：`WindowManager.isIgnoredByArea(frame, for: .reset)` 用**复位专用**阈值（与 #01 各自独立）；命中忽略列表的 App 直接跳过。
- 平滑动画：`NSScreen.displayLink` + `CADisplayLink` + `FrameChaser`（目标/实际分离、像素步长缓出、写专用 AX 元素 20ms 超时、60Hz 写频上限、先 position 后 size）；细节见 `Modules/Core/AGENT.md`，**不要退回时间插值或 `smootherstep`**。收尾只 `getFrame` 读一帧，**不做 `Thread.sleep` 轮询**；中途再次触发先跳终点。部署目标 macOS 14.0。
- 诊断：`Diag.log` / `Diag.windowPID` / `cgRenderedFrame`，只在显式动作路径记录，不进轮询。

## 5. 权限与依赖

- 需要「辅助功能」（AXIsProcessTrusted）：读写窗口位置/尺寸。权限绑定**稳定签名身份** + 固定安装路径 `/Applications/Mac 工具箱.app`；签名变化会让授权静默失效，见根 `AGENT.md` 第 4 节。
- 依赖 Core：`Preferences`、`Notifications`、`WindowManager`、`StageManagerDetector`、`IgnoredAppsStore`、`IgnoredAppsSection`、`SettingsUI`、`Diag`。
- 宿主消费：菜单 `MenuBarController`、独立图标 `StatusItemManager`、设置 `ToolkitSettingsView`。宿主只认能力契约，不 import 本模块。

## 6. 修改指引与验证

- 改菜单文案/勾选 → 只动 `WindowResetModule.menuSpec`；改图标显隐 → 只动 `StatusItemSpec`；两者职责不要混。
- 改复位布局/动画 → 动 `Modules/Core/WindowManager.swift`，并回归 #01（共用 `targetFrame`/动画）。
- 改偏好 → 同步 `Preferences` 的读取器、设置面板、以及 #01 是否该共用。
- 验证：`./build.sh --modules 02`（单独打包）、`--modules 01,02`、`--modules all` 均 0 error/0 warning；运行后确认：菜单 #02 带勾选且点击只切换不复位、菜单栏 `macwindow` 图标随开关显隐、点击图标才复位、动画平滑不卡顿。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
