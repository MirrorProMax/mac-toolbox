# AGENT.md — Core 公共基础模块（#00）

本文件是 `Modules/Core/` 的模块级协作约定。修改本目录或任何依赖它的功能前先读完。公共基础**始终参与编译**、不属于可插拔功能编号；宿主 `App/` 与全部 feature 模块都依赖它。

## 1. 身份与编译边界

- `manifest.json`：`code = "00"`、`kind = "core"`、`moduleClass = null`、`resources = []`。
- `kind = "core"` 的模块由 `scripts/gen_modules.py` **无条件加入编译**，`--modules` 参数无法关闭它；不要在这里放只给某个功能用的东西。
- `sources` 是编译白名单（19 个文件）：**新增本目录的 Swift 文件必须同时登记到 `manifest.json` 的 `sources`**，否则不会参与编译。
- 硬约束：**feature 模块之间禁止互相 import**。任何两个以上功能共用的代码必须下沉到这里（例如 #02-1 亮度与 #02-2 音量共用的 DDC/按键/音频引擎）。
- 宿主不 import 本目录的类，但会调用本目录的 `Preferences`、`IgnoredAppsStore`、`MenuItemFactory`、`WindowManager` 等；改这些公开 API 要同步检查 `App/`。
- 菜单里的「开关项」统一用 `NSMenuItem.toggle`：勾选靠 `state` 显示在菜单最左侧，标题只写「已开启 / 已关闭」。**任何模块都不要在标题里手打 `✓`**，否则勾选位置与 #01-1/#01-2 不一致。

## 2. 文件职责表

| 文件 | 职责 | 谁在用 |
| --- | --- | --- |
| `Preferences.swift` | 所有 UserDefaults 键、默认值、读取器与写入器；忽略列表/窗口模式等类型定义 | 全部模块 + 宿主 |
| `Notifications.swift` | `Notification.Name` 常量 + `.toolboxNativeLevelDidChange` 的 userInfo 键 + `.toolboxBrightnessFloorDown`（0% 档再按降进黑屏） | #01-1/#01-2/#02-1/#02-2/#02-3 + 宿主 |
| `WindowManager.swift` | AX 窗口中心化布局核心：取焦点窗口、目标帧计算、写位置/尺寸、平滑动画 | #01-1 #01-2 及宿主 |
| `StageManagerDetector.swift` | 判断 macOS 台前调度是否开启 | `Preferences.effectiveMargin` |
| `IgnoredAppsStore.swift` | 忽略 App 列表的单例模型（`ObservableObject`），增删改查与持久化 | 设置 UI、#01-1、#01-2 |
| `IgnoredAppsSection.swift` | 忽略列表的共享 SwiftUI 组件（按功能取 `IgnoreFeature`） | #01-1 #01-2 #03 的设置面板 |
| `SettingsUI.swift` | `NumberRow` / `integerFormatter` / `settingsUnitNote` / `PermissionStatusView` | 所有设置面板 |
| `MenuItemFactory.swift` | `NSMenuItem.info(_:)` / `.action(_:target:action:)` / `.toggle(_:isOn:target:action:toolTip:)` 工厂 | #01-1 #01-2 #02-1 #03 #02-2 #02-3 菜单 |
| `DebugLog.swift` | HID 原始上报与跳档日志（`/tmp/media_assistant_hid_events.log`，上限 256KB 自动清） | #02-1 #02-2 按键引擎 |
| `Diag.swift` | `os_log` 诊断（subsystem `com.example.mactoolbox.windowresetter`）+ 窗口 PID/CG 帧匹配 | #01-1 #01-2 |
| `DDCController.swift` | 纯 IOKit DDC/CI：IOAVService I2C 读写、EDID 配对、VCP 读写、`invalidate()` 丢弃唤醒后失效的句柄 | #02-1 #02-2 |
| `DisplayResolver.swift` | 光标所在显示器 → `CGDirectDisplayID` / 名称；`target()` **只认光标所在且支持 DDC 的屏**，光标在 iPad（Sidecar）/ 内建屏上时返回 nil，按键不落空到其它外接屏（无「退回第一台外接」回退，2026-12-03） | #02-1 #02-2 菜单与监听 |
| `DisplayAudioGate.swift` | 判断默认音频输出是否为当前显示器（HDMI/DP 回传），纯函数 `matches` 可自测 | #02-2 |
| `NativeLevel.swift` | 亮度 / 音量按 DDC 百分比步进、档位仅作状态展示、亮度平滑追赶、静音恢复、按百分比直写、实际值落定通知 | #02-1 #02-2 #02-3 |
| `VolumeOSD.swift` | 音量落定时在目标显示器顶部正中显示「灵动岛」风格胶囊浮层（深色药丸 + 喇叭 + 16 段音量格 + 百分比，顶部滑入/淡出；设计参考 MewNotch/boring.notch/Ledge），工具箱吞掉音量键系统原生 OSD 不出现；开关 `Preferences.volumeOSDEnabled`。**只有首次显示播入场动画**：音量瞬时写入，连发每 50~140ms 调一次 show，每次重播 0.22s 滑入会被拽回起点→闪烁；连续更新走 `isVisible` 分支就地刷新+续期，淡出 completion 用 `generation` 守卫防中途误关 | #02-2 |
| `BrightnessOSD.swift` | 亮度 OSD，样式/动画机制与 `VolumeOSD` 一致（深色胶囊 + 太阳图标 + 16 段亮度格 + 百分比），开关 `Preferences.brightnessOSDEnabled`。**触发时机不同**：由 `NativeLevel.writeValue` 在**目标值设定时**调用、显示目标百分比——亮度默认走平滑追赶，连发时只在追上目标那一刻才落定，若照搬音量的「落定触发」会导致按住键全程 OSD 不刷新、松手才弹一次。显示百分比 = 目标 DDC 值 / 该屏 max | #02-1 |
| `OSDCoordinator.swift` | 音量 / 亮度 OSD 互斥：两者 show 都在 main 队列开头 `claim`，后来者立即同步 `dismiss()` 另一方（不排队，避免两个 show 连续入队导致双方互相收起）；自然淡出后 `release`。同一时间屏幕上只有一个胶囊 | #02-1 #02-2 |
| （OSD 布局约定） | 音量 / 亮度 OSD 百分比右对齐到 `bounds.width - 16`；进度条右端按**最宽文本 `100%`** 实测宽度反推并留固定 16pt 间距（`trackRight = numberRight - widestNumber - numberGap`），右端固定、不随位数跳变。不可退回魔法数字（旧 `-64` 让 48.8pt 的 `100%` 左边缘落在 235.2、与进度条右端 236 几乎贴住） | #02-1 #02-2 |
| `LevelKeyEngine.swift` | 按键手感：单击 ±1、连发节奏、按下瞬间锁定目标显示器、到顶停写；看门狗支持 HID 硬件按住状态续期 | #02-1 #02-2 |
| `KeyMonitor.swift` | CGEventTap 捕获 Apple 键盘亮度/音量/静音键（keycode 144/145/160/161/158），`restart()` 供唤醒重建 | #02-1 #02-2 |
| `HIDKeyMonitor.swift` | IOHIDManager 捕获 K380 等 Consumer Control 键（usage 0x6F/0x70/0xE9/0xEA/0xE2），维护 `heldUsages` 硬件按下状态供引擎看门狗续期，`restart()` 供唤醒重建 | #02-1 #02-2 |
| `MediaLevelService.swift` | #02-1/#02-2 双通道统一运行时：`start(brightnessAvailable:volumeAvailable:)` / `reconfigure()` / 菜单动作 | #02-1 #02-2 + 宿主 |

## 3. Preferences：关键键与默认值（改前必读）

所有键集中在 `Preferences`，`UserDefaults.standard`。**未写入与显式 0/false 必须区分**：多处先判断 `object(forKey:) != nil` 再取值，正是为了让用户显式设 0 生效；不要改成「取到 0 就用默认」。

| 键常量 | 默认值 | 说明 |
| --- | --- | --- |
| `stageManagerDetectKey` / `marginKey` | `true` / `245` | 台前调度预留；`effectiveMargin` 由开关 + 系统状态共同决定，允许显式 0 |
| `windowResetKey` / `adaptiveCenterKey` | `true` / `true` | #01-2 独立按钮显示、#01-1 后台监听 |
| `narrowWidthSourceKey` / `minimumWidthKey` | `.halfScreenWidth`(0) / `1710` | 窄窗口模式与最小宽度保底 |
| `portraitAdaptiveKey` | `false` | 高>宽时优先竖屏布局 |
| `brightnessEnabledKey` / `volumeEnabledKey` | `true` / `true` | #02-1/#02-2 通道开关 |
| `brightnessOSDEnabledKey` | `true` | 亮度 OSD 浮层开关（#02-1），关掉后调亮度不再弹浮层 |
| `volumeOSDEnabledKey` | `true` | 音量 OSD 浮层开关（#02-2），关掉后调音量不再弹浮层 |
| `dropZoneAutoShowKey` | `true` | App 层「应用设置 → 文件投放区」开关：拖动文件时自动展开接收区域（所有文件类功能共用）；关后仍可拖到图标展开 |
| `smoothAnimationKey` | `true` | **#01-2 窗口动画与 #02-1 亮度渐变共用**的平滑开关 |
| `animationStepPtKey`（落盘键名仍是 `animationStepPx`） | `100`pt | **仅 #01-2**：每帧步长（宽度/高度每帧总变化量，对称收缩时左右缘各分步长/2，合计仍为步长），范围 0~100，**0 = 瞬移**，越界回落 100。无时长键（`animationDurationKey` 2026-12-02 删除） |
| `adaptiveCenterStepPtKey`（落盘键名仍是 `adaptiveCenterStepPx`） | `100`pt | **仅 #01-1 离散居中**（首次激活/跨屏/磁吸）：PositionChaser 每帧推进的距离（纯位置 1:1，不 ×2），范围 0~1000，**0 = 瞬移**。与 #01-2 步长完全独立（见 Core/WindowManager 两套 chaser） |
| `adaptiveCenterAnimationKey` | `true` | **仅 #01-1 离散居中的「居中动画」开关**：关闭后离散居中直接瞬移到目标（不启动 PositionChaser），#01-1 其余功能不受影响 |
| `hapticStrengthKey` | `.light`(0) | #01-1 磁吸震动，默认轻；`HapticStrength` rawValue 是持久化契约不可改 |
| `ignoreResetAreaKey` / `ignoreAdaptiveCenterAreaKey` | `240000` | 两功能各自独立的面积阈值（≤ 阈值跳过，0 = 不启用）。`ignoreResetArea` **只约束自动复位（#01-3）**；手动点复位（#01-2）绕过它（2026-12-11 用户要求） |
| `snapRatioPercentKey` | `8` | #01-1 中心磁吸范围占可见区宽/高的百分比，clamp 1~20 |
| `ignoredAppsKey` | 见下 | `[IgnoredApp]` JSON；默认含 iPhone 镜像 `com.apple.ScreenContinuity`，仅勾 `skipReset` |

- 派生读取：`effectiveMargin`、`narrowWidth(for:)`、`windowAreaThreshold(for:)`、`snapRatio`、`ignoredApp(for:)`。
- 写入器会发通知：`setWindowReset`→`.toolboxWindowResetDidChange`、`setBrightnessEnabled`→`.toolboxBrightnessDidChange`、`setVolumeEnabled`→`.toolboxVolumeDidChange`；**`setAdaptiveCenter` 不发通知**，由 #01-1 模块自己发 `.toolboxAdaptiveCenterDidChange`。
- 持久化键格式是兼容契约，不可改：`windowMode.<bundleID>`、`effectiveFrame.<mode>.<bundleID>`（值 `"x,y,w,h"`）、`NativeLevel.<channel>.<stableKey>`（stableKey = `"%04X-%08X"` vendor+serial）。
- 迁移：旧键 `minimumWindowArea` 保留不删（便于回滚）；两新键各自判断「已存在（含显式 0）不动」；`ignoredApps` 显式空数组必须保持为空；读取按 Bundle ID 去重。
- 类型：`NarrowWidthSource`(0/1)、`WindowMode`(0/1，rawValue 不可改)、`HapticStrength`(0/1/2 → pattern `.alignment/.generic/.levelChange`，脉冲 1/2/2)、`IgnoredApp: Codable`（两个 bool 为 true = 对应功能不生效）、`IgnoreFeature`(.reset/.adaptiveCenter/...)。
- **忽略列表优先于面积阈值**：列表里的 App 直接跳过，不再叠加面积规则；未列出的才走面积阈值。

## 4. 关键机制

### WindowManager（#01-1/#01-2 共用）
- 主入口 `adjustCurrentWindow()`（#01-2 点图标）、`targetFrame(for:frame:visible:screen:margin:)`（记忆模式目标布局）、`applyLayout(_:to:mode:bundleID:)`。
- **手动复位绕过面积门槛（2026-12-11 用户要求，不可回退）**：`adjustCurrentWindow()` 的唯一跳过条件是 App 模式记录为「忽略」——手动点复位是明确意图，小窗口（面积 ≤ `ignoreResetArea` 阈值）也要尝试复位；此前「无模式记录时按面积 `return`」的门槛已删除。「忽略复位的窗口面积」阈值现在**只约束自动复位（#01-3 激活对齐，`ReopenRealignment`）**。两道独立保护仍在：忽略态 App 跳过、与屏幕等大的桌面窗口跳过（防把 Finder 桌面拖走）。
- 读：`focusedWindow()`、`getFrame()`、`judgingFrame()`、`readStableFrame`（同步阻塞、0.8s/25ms，**只用于显式动作**，禁止进常驻轮询）、`isSystemOverlay(_:)`（#01-1/#01-3 共用的系统浮层判据：`AXSystemDialog` / `Quick Look` 子角色、quicklook 进程、/System/ 非 regular 进程、Finder 下 `AXMain=false` 的窗口）。
- **空格预览 Quick Look 面板排除（2026-12-22）**：Finder 空格预览时 Quick Look 面板会成为 Finder 的 AX 焦点窗口，实测 `subrole="Quick Look"`、`title="快速查看"`、归属 `com.apple.finder`、`AXMain=false`，尺寸随图片比例变化（470×891 / 732×891 / 1304×763）。若参与 #01-3 激活对齐/记忆采样，会被误当 Finder 布局触发复位并污染 `effectiveFrame.1.com.apple.finder`；`isSystemOverlay` 统一识别，#01-1 与 #01-3 都必须调用。
- 写：`setPosition`（#01-1 自适应居中只用它，永不写尺寸）；`setFrame` / 动画里的 `writeAXSize` 只由 #01-2 复位使用。**没有 `setVerticalFill` / `setHorizontalFill`**（贴边补齐已移除，它曾把窗口拉到上下/左右铺满）。
- **按轴独立可拉伸探测（2026-12-08）**：`applyFrame` 入口用 `resizableAxes()`（原 `canResize` 整窗一刀切已废弃）横向 / 纵向分别 ±4pt 双向探测——横向只写宽度、纵向只写高度。某轴拉不动（如「设置」宽度固定但高度可变）就把该轴的尺寸 + 位置都写回 from 当前值（既不拉伸也不平移，避免固定宽窗口被拽到目标 x 挪位），另一轴照常；两轴都拉不动才整体跳过。做法是构造 `resolvedTo` 裁剪目标帧后透传给下游 `setFrame`/`setTarget`/`recenterToActual`，固定轴的收尾居中自然以 from 为锚。探测每轴写回原尺寸清残留。
  - ⚠️ **步长必须 ≥ 4pt，不能用 ±1pt**：AX 上报的窗口帧是整数化的，真实宽度 740.5 会报成 741；此时写 742 / 740 都能「对上」（740 就是真实宽度）→ 固定宽度窗口被判成可拉伸 → 把它的 x 拽向目标位置，用户看到「打开设置 App 往左飘一下」。4pt 压过 0.5pt 的整数化误差上界。代价：真正可拉伸的窗口会有一次 4pt 抖动，只在显式动作路径发生。
  - ⚠️ **探测前必须先用 `isFrameSettled()` 挡住「帧还在动」**（读两帧间隔 60ms、四项都在 0.5pt 内，且与调用方拿到的帧一致）。否则冷启动 / Dock 打开时的系统开窗动画会污染探测：动画自己走到探测步长的那一刻被当成「App 接受了拉伸」。判不稳定时 `applyFrame` 返回 `false`，#01-3 走 `retryCheck` 等下一轮。
  - **结论缓存给 #01-1**：`applyFrame` 探测后写 `Preferences.setHorizontallyFixed(!axes.horizontal, for: bundleID)`；#01-1 读 `Preferences.horizontallyFixedApps` 决定**完全不碰固定宽度窗口的位置**。存在理由：#01-1 只许写 `AXPosition`、永远不能自己探测（探测要写 `AXSize`），只能共享 #01-2 的结论。固定的工具 / 面板窗居中毫无意义，动它就是「多余地飘一下」。
  - 兜底 **`restoreHorizontalIfRefused()`**：目标明确要横向变化（> 4pt）而实际宽度几乎没变（≤ 2pt）却把 x 拽走了 → 判定 App 拒绝横向拉伸，把 x 还原成 from 的 x（尺寸 / y 保留系统实际值）。探测被慢 App（AX 写入动画 > 120ms）骗过时由它收拾残局。
  - **裁剪后与当前帧差 < 2pt 直接 no-op 返回**，不起 chaser：固定宽度窗口每次激活都会走到 `applyFrame`，白跑一次动画只会带来无意义抖动（实测「设置」每次激活都做 1319→1320 的 1pt 高度动画）。
- **平滑动画 = 目标 / 实际分离 + 独立 chaser + 点步长缓出曲线（2026-12-02 定稿，2026-12-03 步长拆分试验中）**：触发时 `setTarget()` 只定义几何目标（`FrameChaser.targetAX`，只读）和用户步长（`stepPt`，`Preferences.animationStepPt` 默认 100pt，范围 0~100，0 = 瞬移），`FrameChaser.actualAX` 由 chaser 独占推进（初值=起点）。**步长拆分（用户试验参数）：size 每帧推进 stepPt（宽度总变化 = stepPt），position 每帧至多 2×stepPt**——平移段两缘同步快速对齐、尺寸展开放慢，缩小左上/右下两缘观感速度差；稳态下位置每帧只需 stepPt/2 跟随尺寸收敛，2× 上限让位置始终先到位。**每个有效帧用 `advance()` 推进——不按时间。`advance()` 是缓出（ease-out）曲线：远端全速巡航，只在最后 1/4 步长的收尾区内按剩余距离的 1/2 衰减，最小步长固定 1pt、剩余 ≤1pt 吸附到目标**（2026-12-24 修正：旧版收尾区 `< step` + 1/4 衰减，因 position 步长是 size 的 2 倍导致位置提前减速、中心漂 ~130pt 且尾段 20 帧磨蹭；天气 App 实测 28 帧/2s → 13 帧、中心漂移 ≤12pt）（线性模型终点「最后一帧突然停住」；缓出让结束前有一段肉眼可见的减速）。#01-2 与 #01-1 共用此 `advance()`（#01-1 是纯位置移动、步长 1:1，不 ×2）。**中心锁定分支（2026-12-24 定稿：线性等速 + 拉伸/移动交替提交）**：起点与终点中心重合（≤2pt，如天气宽窄模式切换）时 `FrameChaser.centerLocked=true`，位置由「目标中心 - 当前尺寸/2」严格推导，用 `linearStep()` 每帧固定走 **`chaser.stepPt`**（即设置里的步幅 `animationStepPt`，默认 100pt；2026-12-24 修正掉硬编码 10pt，剩余不足一步直接吸附）。**偶数帧写 size、奇数帧写 position，每帧仍只发一条 AX IPC**：两帧合成一次「左右缘对称内收」，拉伸与移动穿插进行，解决此前「只写 size → 一路单边拉伸、终帧 setFrame 才整体归位」的视觉割裂；中心只在 ±5pt 内微抖不累积，终帧 `setFrame` 精确对齐。WorkBuddy 实测（宽↔窄 750pt）：步幅 20pt 时 **38 帧 / 0.65s**（每帧 20pt）；步幅 100pt 时 8 帧 / 0.15s（每帧 100pt）；此前硬编码 10pt 时为 75 帧 / 1.40s（~53fps，平均帧间隔 18.9ms，最大 57ms），CGWindowList 高频采样证实左右缘交替推进、中心稳定在目标 ±5pt；此前对比：交替 5pt 为 150 帧 / 2.63s（~56fps，中心 ±2.5pt）、只写 size 150 帧 / 2.68s、线性 50pt 为 15 帧 / 0.32s（用户嫌跳得快）、线性 2pt 为 375 帧 / 7.35s（~51fps）、`easeOut` 缓出 21 帧 / 1.25s、旧版 13 帧 ×100pt 硬跳 + 尾段碎步。`chase()` 单帧推进 + 去重写 AX，`finishChasing()` 四边追上后 `stop()`（displayLink invalidate + 引用清空，`activeChaser=nil`）→ **后台归零，直到下一次触发新建 chaser**。`chaserState()` 供诊断读当前目标/实际。中途再次触发先 `finishActiveChaser()` 把实际跳到目标，避免中间帧污染布局判定。**不要再退回「按时间插值」或「触发者每帧自己算插值」的写法。**
  - `NSScreen.displayLink` + `CADisplayLink`；部署目标 macOS 14.0 下限即为此。`smootherstep` 已删除（步长模型不用）。
  - **写专用元素 + 20ms 消息超时（根治卡顿）**：AX 写入是同步跨进程 IPC，元素默认继承全局消息超时（可达数秒）；目标 App 主线程一忙，displayLink 的 tick 被单次写入拖住几十~几百 ms → 帧间隔忽长忽短。`setTarget()` 里按 pid 新建独立元素（`AXUIElementCreateApplication` + `kAXFocusedWindowAttribute`，先与原窗口帧比对容差 1pt 防焦点切换写错窗口），`AXUIElementSetMessagingTimeout(candidate, 0.02)` 压到 20ms（头文件：超时只作用于该元素实例、必须为正数，0=回退全局），写入发完即走、错误码忽略，消息仍会送达执行。逐帧写只走 `writer`；读与终帧 `setFrame` 仍走 `window`（默认超时，可靠）。
  - **写频上限 60 次/秒**：ProMotion 120Hz 下 displayLink 每 tick 都写会超出目标 App 的 AX 处理能力而积压。距上次写入 <1/61s 的 tick 直接跳过（不推进、不写）；步长按「有效帧」计，跳帧只是少走一步。所以**总时长 = 需要移动的距离 ÷ 步长 ÷ 60Hz**，与刷新率无关。
  - **位置向目标中心收敛**：位置目标取「目标中心 - 当前实际尺寸的一半」，随尺寸同步推进。App 夹断宽度（最小宽度）时窗口只是「窄着居中」不偏航；尺寸到位后该式收敛为固定目标位置，位置随后追上。
  - **位置 / 尺寸独立去重**：变化 >0.01pt 才写对应 AX 属性，减少无意义的跨进程调用。
  - **写入顺序固定「先 position 后 size」（2026-12-03 用户指定试验）**：AX 没有原子「写整帧」API，position/size 是两条独立 IPC 消息、目标 App 按到达顺序依次应用——先 position 时窗口先整体平移到本帧位置（两缘同步），size 随后绕新左上锚点扩张（右/下缘再伸出）；瞬态方向与「先 size 后 position」（右/下缘领先一拍）相反。曾试过逐帧交替抵消偏差，用户改为固定此顺序验证观感。完全同步在 AX 体系内做不到，这是 API 结构限制。
  - **收尾不阻塞**：`finishChasing()` / `finishActiveChaser()` 到位后只 `getFrame` 读一帧交给 `recenterToActual`，**不要调 `readStableFrame`**（内部 `Thread.sleep` 轮询最多 0.8s 会冻结主线程）。`readStableFrame` 只留给一次性写入路径（无动画分支 / `applyLayout`）。
  - `onFinish` 闭包签名是 `((CGRect) -> Void)?`，参数是落定帧，供 `applyFrame` 记忆有效布局；`setTarget` 的步长非法/无屏兜底分支也要把该帧传回。
- Cocoa↔AX 的 y 翻转用 `NSScreen.screens[0]` 高度；`isCenterAligned` 门禁必须放最外层（窄模式 `byAspect` 是 `||` 兜底）。

### DDC / 按键 / 音频（#02-1/#02-2 共用）
- `DDCController`：私有 `@_silgen_name` 调 IOAVService；`DisplayDevice.isManagedByToolbox` 是**唯一管辖判定**（外接 + `CGDisplayIsBuiltin == 0` + EDID 厂商号 ≠ `0x0610` 即非 Apple）；`externalDisplays()` / `ddcDisplay(for:)` / `deviceLocked(for:)` 三处都按它过滤，所以内建屏、iPad Sidecar、Studio Display 这类 Apple 屏既拿不到目标也写不进去；chip 地址 0x37，MCDP29XX 用 0xB7；VCP `0x10` 亮度、`0x62` 音量；`setVCP` 读→clamp→写→回读，`writeVCPOnly` 单次写供高频动画/连发；串行 queue；回复校验失败重试一次。
- `NativeLevel`：**亮度与音量统一按 DDC 百分比步进**（2026-12-08 亮度从 16 档改为百分比）。每次按键 `next = 目标 ± max(1, round(max × stepPercent / 100))`，clamp 到 `0...max`（0 = 亮度全灭 / 音量静音）。步幅：亮度 `Preferences.brightnessStepPercent`（**默认 5%**，范围 1~50）、音量 `Preferences.volumeStepPercent`（**默认 4%**，2026-12-09 用户要求 1%→2%→5%→4%）。⚠️ **步进以目标值为基准累加，不能用实际值**：亮度走平滑追赶、实际值滞后，若每步从实际值加减，连发会被重置成「实际 ± 步幅」而退化成匀速滑动，「每按一次走 5%」的语义丢失。16 档 `levelCount` 只剩**状态展示**用途（设置页 / 状态文件 / 静音恢复），按百分比反推；`ddcValue(for:level:)` 只给 `setLevel`（静音恢复）用，不再参与按键步进。`setLevel`、`step`（百分比步进）、`setPercent`（0~100 连续）都汇入 `writeValue`，**不要再抄一份动画逻辑**。
  - **单一写入出口 + 目标值层统一（2026-12-08 重构，不可回退）**：`writeValue` → `writeToDisplay(value:id:)` 是**唯一的亮度/音量写入出口**，只写 DDC（`DDCController.writeVCPOnly`，VCP 0x10/0x62）。键盘、菜单、#02-3 桥**全都只写目标值**，实际值只有本类 `chaserTimer` 一个追赶器——不存在第二个能直接写 DDC 的组件。#02-3 桥当年自建 `BrightnessChaser`（120ms/帧）直接写 DDC，逼出 `adoptExternalWrite`（登记缓存）和 `.toolboxNativeLevelWillChange`（用户接管取消追赶）两个补丁；现按用户架构主张（「DDC 是实际值层的事，各方只在目标值层互动」）把桥改为逐台调 `setPercent`，两补丁连同 `BrightnessChaser` 类全部删除。⚠️ 不要再让任何模块绕过 `writeValue` 直接写 DDC。
  - **只管非 Apple 的外接显示器，没有软件调光后端（2026-12-09 用户明确）**：`#02` 的目的是管理「非 Apple」的显示器。内建屏、iPad Sidecar（随航 / 连续互通）、Apple 外接屏（Studio Display 等）一律不归本工具——它们由 macOS 原生接管：光标落在这些屏上时 `DisplayResolver.target()` 返回 nil，`KeyMonitor` 放行原始事件（系统自己调、自己出 OSD），DDC 写入侧也被 `deviceLocked` 挡住。因此 `SoftwareBrightness`（CoreDisplay `CoreDisplay_DisplaySetUserBrightness`）与 `isSoftwareOnly` / `softwareDisplayIDs` 已整体删除，**不要为了「支持内建屏」再把软件调光加回来**；`V-` / `B-` 前缀只剩 `DisplayDevice.isLegacyUnmanagedKey` 用来把历史遗留的 HA 映射行从设置界面滤掉。
  - **目标值层 last-write-wins，不做任何保护（2026-12-08 用户定稿）**：键盘、菜单、#02-3 桥都只写目标值，**谁后写谁生效**，迟到的写入覆盖先到的一律接受——「滞后就滞后，目标值接受任何修改」。不需要优先权、不需要「用户接管」、不需要抑制回传：① 单追赶器下 settle 永远反映最后写入的目标，天然后写覆盖；② 桥回传的去重（`lastPublishedBrightness`）已能挡住「HA 命令→目标→落定→上报 HA」的回环（HA 每条命令先乐观上报目标值，落定回传值与之相等或经映射舍入一致即被去重）。曾加过 `suppressNotifyKeys` 抑制 + 按键清标记的机制，2026-12-08 用户指出「没必要给键盘加保护」后删除——那是给双写入器擦屁股的补丁残留。
  - **「目标值 + 实际值」匀速追赶，不要改回时间插值动画**：`targetValues` 只被 `writeValue` 推进（按键连发 / 灯跟随都只是把目标推远，不重启任何动画），`actualValues` 由常驻 `chaserTimer`（全实例唯一）匀速向目标移动，**每 tick 走 1% 满量程**（`max/100` 个 DDC 单位，至少 1），间隔由 `Preferences.chaseStepIntervalMs` 控制（默认 30ms，可调 1~1000，设置页「步进间隔」开放实测；速率按百分比归一，不同满量程走完时间一致），追上即停。匀速 = 每步真实改变亮度，没有死区；连发不重启循环，节奏恒定不抖。历史上踩过的坑：`smootherstep` 插值 + `round()` 首尾增量不足 1 被抹成重复写入 → 「按了没反应突然跳变」；改成逐整数步进后仍因连发反复重启动画而抖 → 最终定型为本模型。写失败保留旧实际值，下一步按绝对方向逼近不受影响。
  - **状态回传只在落定时发一次**（`postLevelDidChange`）：平滑路径在 `next == target` 那一刻、瞬时路径在写完 DDC 后，用全局队列异步 `.post(.toolboxNativeLevelDidChange)`，userInfo 带 `channel` / `stableKey` / **实际 DDC 值按该显示器 max 换算的百分比**（不是 16 档档位）。**绝不**在每 20ms 的 tick 里 post，也**不要**在 Core 里同步等待订阅者——按住键连发时目标持续前移、chaser 不收敛，全程只产生一条通知。#02-3 的 HA 桥据此把**本机**调光同步到家庭 App；桥自己下发的写入同样会触发落定通知回传，但被 HA 侧的值去重挡住（幂等，不会抖动）。同一处音量分支还会调 `VolumeOSD.shared.show(percent:displayID:)`：工具箱吞掉音量键后系统原生 OSD 不会出现，浮层显示的是真实 DDC 百分比；开关 `Preferences.volumeOSDEnabled` 每次显示时现读，关掉后完全不弹窗。
  - **亮度 OSD 由 `writeValue` 在目标值设定时触发（不是落定时，2026-12-13）**：`showBrightnessOSD(value:key:)` 把目标 DDC 值按该屏 max 换算成百分比交 `BrightnessOSD.shared.show`。**不要挪进 `postLevelDidChange`/chaser 收敛回调**——亮度平滑追赶下连发时 chaser 不收敛，落定触发会让按住键全程 OSD 不动、松手才弹一次。开关 `Preferences.brightnessOSDEnabled` 每次现读。`BrightnessOSD` 与 `VolumeOSD` 是两套独立实例，别合并。
- `LevelKeyEngine`：单击立即 ±1，连发间隔 140ms→50ms 递减，`newPressGap=0.45s`、`releaseTimeout=1.5s`，按下瞬间锁定目标显示器，到顶/到底停写。**长按不能只看 down 事件续期**：K380 等 HID 键盘长按只发一次按下、不发系统连发，`HIDKeyMonitor` 用 `heldUsages` 维护硬件按下状态并传 `holdCheck` 闭包，看门狗/连发判据都改走 `sessionActive()`——硬件仍按住就每 1.5s 续期看门狗、连发不中断；CGEventTap 路径不传闭包，仍靠系统连发 down 续期。踩坑：`releaseTimeout` 曾把 1.5s 后的长按误判成松手，长按到一半卡住必须重新按（2026-12-08 修复）。
  - **亮度 0% 档再按降低 = 独立黑屏档（2026-12-21）**：亮度通道在**全新按下**（`isNewPress`）、目标 DDC 已为 0、方向为降时，发 `.toolboxBrightnessFloorDown` 通知后 return，不调 `fireStep`。连发到 0 后按住不放走 `isNewPress=false` 分支，不会重复发——松手后再按才算新的一档。这让「0% 最低亮度档」与「黑屏档」成为相邻两档（黑屏由 HADisplayBridge 消费该通知）。**不要**把这条判断放进 `fireStep`——那里连发帧也会进来，长按到底会误触发黑屏。
- `KeyMonitor` / `HIDKeyMonitor`：`enabledChannels` 是放行开关，未启用通道事件放行给系统（CGEvent 路径返回原 event，HID 路径直接 return）；音量键还需过 `DisplayAudioGate.isDisplayOutput` 双重门槛。

### MediaLevelService（多路隔离的唯一收口）
- `start(brightnessAvailable:, volumeAvailable:)` 两个标志用 `||` 取并集；`reconfigure()` 算 `available && Preferences.xxxEnabled` → `enabledChannels` 同时赋给两个 monitor；（AudioMonitor 已随 HomePod 自动切回功能于 2026-12-07 整体移除。）
- **唤醒 / 解锁后必须重建输入链路**：锁屏与睡眠会拆掉 CGEventTap 会话、关掉 IOHIDManager 设备句柄、让 IOAVService 失效。`observeSessionResume()` 同时监听 `NSWorkspace.didWakeNotification`、`screensDidWakeNotification`、`sessionDidBecomeActiveNotification` 与分布式 `com.apple.screenIsUnlocked`，合并后延迟 2s 执行 `DDCController.invalidate()` + `KeyMonitor.restart()` + `HIDKeyMonitor.restart()` + 重新 `syncFromDisplay`。**不要只依赖 tap 回调里的 `tapDisabledByTimeout` 重启用**：睡眠后 Mach port 可能已死，回调不会再来，`isRunning` 仍是 true。状态文件里的 `tapEnabled` / `hidRunning` 用于区分「已启动」与「实际可用」。**重建后的 `syncFromDisplay` 必须拒收脏读数**（2026-12-17 实测 Mi Monitor：唤醒后 DDC 先回 `max=0xFFFF=65535、cur=0` 的占位回复，照单全收会把步幅算成 ±3277、百分比按 /65535 显示——OSD 显示 5% 而屏幕全亮、按键明暗闪烁）：`NativeLevel.syncLocked` 丢弃 `max ≥ 0xFFFF` 或超过已缓存良好值 4 倍的读数，保留唤醒前缓存并 1.5s 后重读一次。
- 合并后由 #02 模块一次登记两条通道，未启用的那一路键必须放行给系统。**不要**简化成忽略偏好开关的「媒体总开关」或无条件接管。

## 5. 不可随意改动 / 踩坑清单

1. **宿主源码列表在 `build.sh` 硬编码**；新增 `App/` 下 Swift 文件要同步改那里。Core 文件只在 `manifest.json` 登记。
2. 命令行 `swiftc` 无 SwiftUI 宏插件：`@State` 不可用，状态容器统一 `ObservableObject + @ObservedObject` 单例（见 `IgnoredAppsStore`、`ExitLockModule`）；`@AppStorage` 可用，但写入后要调 `Preferences.setXxx` 才发通知即时刷新。
3. 台前调度判据：`/usr/bin/defaults read com.apple.WindowManager GloballyEnabled`，读到明确值即返回；`AutoHide` 不是台前调度开关。
4. 签名身份必须稳定：固定自签名 `MacToolbox Local Signing`（私钥只进钥匙串、禁止入库），ad-hoc 的 cdhash 每次变会让 TCC 授权静默失效；App 固定安装到 `/Applications/Mac 工具箱.app`。容器**不得**带 `com.apple.developer.web-extension` entitlement（Launch failed 163），签名禁止 `--deep`。
5. `Info.plist` 的 `NSAccessibilityUsageDescription` 与 `main.swift` 的 `.accessory` / `LSUIElement` 必须保留。
6. `gen_modules.py` docstring 写 `resources.txt`，实际产出与 `build.sh` 读的是 `resources.tsv`；`build/.generated/` 是产物禁止手改。
7. 忽略列表 UI 的 `addCandidates` 排除自身 App 与已存在项，`addFromFile` 用 NSOpenPanel 读 Bundle ID。
8. **macOS 27.3 内建亮度键的接管路径（2026-12-30 订正）**：
   - **已实测排除**：Apple 内建键盘 F1/F2 在 27.3 上不发带负载的 `NX_SYSDEFINED` 给 CGEventTap（探针只见 `type=14, data=0x0, keycode=0` 手势事件），也不经 `IOHIDManager` Consumer Control 页；「输入监控」+「系统与 App 保护覆盖」授权并重启 App 后仍抓不到。合成 `NX_SYSDEFINED keycode=144` 能被 `KeyMonitor` 正常识别 → 解析与 tap 没坏。**但「不可接管」的结论是错的**：BetterDisplay 在 27.3 上仍能接管，走的是下面这条「受限访问」路径。
   - **BetterDisplay 的机制（官方文档确认）**：27.3 起默认 **Limited Access（受限访问）**＝「有针对性的键盘映射 + 注册备用功能键快捷键」，免额外权限。具体：用 `hidutil UserKeyMapping` 把内建亮度/音量键在 HID 层重映射到空闲的 **F13–F20**（备用亮度键优先 **F14=0x65 降 / F15=0x66 升**，其余依次 F16–F18、F14、F15、F19、F13、F20），使原生亮度快捷键（绑在 F1/F2）不再被触发；同时用全局快捷键监听映射后的 F14/F15，自己执行 DDC + OSD；退出时移除自己的映射。**Input Monitoring** 模式在此之上加仅监听 event tap 抑制原生操作；**Full Access** 才是主动事件 tap，对应 27.3 的「系统与 App 保护覆盖」。
   - **本轮 `hidutil` 试验失败的原因（别再照抄）**：当时目标键写成了 `0x700000068/69`（实为 F17/F18，不是 F13/F14），且两个源 usage（Consumer `0xC0000006F/70` 与键盘页 `0x70000003A/3B`）撞到同一目标键造成映射冲突，同时未注册任何对应快捷键监听。试验映射已 `hidutil property --set '{"UserKeyMapping":[]}'` 还原。
   - **已落地的两件套实现（`NativeKeyRemap.swift`，提交 ebaacfb）**：`MediaLevelService.reconfigure()` 在亮度通道启用时调 `NativeKeyRemap.install()`，停用时 `uninstall()`。install 读 `hidutil property --get UserKeyMapping`（注意回读是 Dst 在前、Src 在后，且多个 RegistryID 重复同一组，需去重），先剔除上次强杀遗留的同名条目，再按候选池 F14/F15→F16–F19→F13/F20 选空闲备用键，写 `0xC0000006F/70`（Consumer Control 亮度 +/-）→ 目标键映射；同时用 Carbon `RegisterEventHotKey` 监听对应虚拟键码（F14=107/F15=109），回调走 `LevelKeyEngine.brightness` + OSD，目标屏 `DisplayResolver.target() ?? externalDisplays().first`。uninstall 只删自己写入的精确 Src/Dst 条目，保留用户其它映射；下次启动自愈清理崩溃残留。`hidutil` 编码 = `(usagePage << 28) | usage`，F15 = `0x700000066` = 1879048294。
   - **另一条通用兜底**：`KeyMonitor.consumesCustomLevelShortcut` 识别 `⌃⌥↑/↓`（外接屏亮度 ±）与 `⌃⌥←/→`（外接屏音量 ±），复用 `LevelKeyEngine` / OSD，不依赖系统键盘映射。
   - `DisplayResolver.cursorPoint()` 统一用 `NSEvent.mouseLocation` 转 CG 坐标（主屏高度减 y），禁止在 CGEventTap 回调里用 `CGEvent(source: nil)?.location`。DDC 设备发现是通用 EDID 枚举，不需要为某台显示器加专属配置；L27qe 的 EDID 0x18 DDC/CI 位为 0 但 I2C 实测可读写，别按该位过滤。
   - 早先「状态字节位布局 `data & 0xFF` vs `(data >> 8) & 0xFF`」的归因已被证伪。全量留痕保留在 `KeyMonitor` / `HIDKeyMonitor`，便于后续系统版本变化复查。

## 6. 修改指引与验证

- 改公共偏好/类型 → 全局搜索该键的所有读写点，确认默认值、clamp、通知、持久化格式一致。
- 改窗口/DDC/按键引擎 → 在真实硬件上验证：#01-2 平滑复位、#01-1 居中与震动、#02-1 亮度渐变、#02-2 音量跳档；看菜单信息行与 `/tmp/mactoolbox_media_status.txt`（开关 / 按键 / 唤醒时即时刷新，不再常驻定时器）。
- 编译验证：`./build.sh --modules all`，以及 `--modules 01`、`02`、`01,03`、`02,05` 等组合必须 0 error/0 warning（验证 Core 无 feature 交叉引用）。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节：禁止真实姓名、个人路径（`/Users/<用户名>/...`）、设备 UID、凭据入库。
