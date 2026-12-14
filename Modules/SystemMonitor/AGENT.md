# AGENT.md — #07 系统监控模块

本文件是 `Modules/SystemMonitor/` 的模块级协作约定，修改前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "07"`、`name = "系统监控"`、`symbol = "gauge.medium"`、`kind = "feature"`、`moduleClass = "SystemMonitorModule"`。
- 源文件：`IndicatorKind.swift`（共享类型/跨进程约定）、`SystemMonitorModule.swift`（模块类，只剩设置面板）、`SystemMetrics.swift`（四项采集）、`RingIcon.swift`（圆环绘制）、`SystemMonitorSettings.swift`（四选项卡设置面板）、`Helper/`（四个独立图标 app 的源码）。
- 编号 #07 曾属于 HomePodConnect（2026-12-04 移除），2026-12-10 用户决定**复用**给本模块（推翻「主编号不复用」旧约定）。
- **四个子功能**（2026-12-11 用户要求正式拆分，便于按 `#07-N` 沟通；编号 = 设置面板选项卡顺序）：
  - **#07-1** CPU 占用率（偏好键 `systemMonitorCPU`，图标标签 `CPU`）
  - **#07-2** GPU 占用率（`systemMonitorGPU`，`GPU`）
  - **#07-3** 内存压力（`systemMonitorRAM`，`RAM`）
  - **#07-4** 芯片温度（`systemMonitorTemp`，`TMP`）
  - 设置面板 `SystemMonitorSettings.swift` 与 #01 / #02 一样用 `TabView` 分四个选项卡（页签 `1. CPU / 2. GPU / 3. 内存 / 4. 温度`，选中页存 `settingsTab.07`），每页只有一个「启用」标签 + 开关，GPU 页另有一行「取最近 N 次」（默认 3，范围 1–10）。偏好键不含编号，子功能增删不影响已存设置。

## 2. 四个图标 = 四个独立 helper App（核心架构，改动要谨慎）

- **为什么拆**：macOS 27 把同一 App 的多个菜单栏图标视为一组，⌘ 拖动会一起动。拆成四个独立 bundle ID 的 App 后，系统视为四个独立图标，才能各自 ⌘ 拖动排序、各自被系统隐藏。这是 2026-12-11 用户拍板的方案。
- **bundle ID**：`com.example.mactoolbox.status.{cpu|gpu|ram|temp}`（`IndicatorKind.bundleID`）。四个 helper 共用一份二进制 `StatusHelper`，靠 bundle ID 尾缀决定画哪个圆环（`Helper/main.swift`）。
- **放置与签名**：helper app 放在主 App 的 `Contents/Library/LoginItems/StatusHelper-{kind}.app`，build.sh 编译后用与主 App 相同的固定自签名证书分别签名，再签外层主 App（外层签名覆盖内层）。`Helper/StatusHelper.entitlements` 是空 dict——开关走 plist，helper 不需要 App Group entitlement；禁止把主 App 的 group entitlement 拷进来。
- **选择性打包**：`build.sh` 先算 `INCLUDES_STATUS`，仅打包 07 时把 `App/StatusHelperHost.swift` 加入源码、传 `-D INCLUDE_STATUS_HELPERS` 并编译四个 helper。`ToolboxAppDelegate` 里的 helper 调用全部包在 `#if INCLUDE_STATUS_HELPERS` 内；不含 07 时 `IndicatorKind` / `StatusBridge` 不存在，宿主代码必须一起裁掉，否则 `--modules 01` 编译失败。
- **`autosaveName`**：每个 NSStatusItem 设 `item.autosaveName = kind.bundleID` + 固定 accessibilityIdentifier/label，让系统按名字记住各自位置（否则成为 Item-0/1/2/3，重启后顺序乱、管理器分不清）。
- **首次生成顺序**（2026-12-11 用户定）：目标屏幕从左到右**按模块编号升序 + 工具箱最右**（当前 `窗口复位(#01-2) → CPU → GPU → RAM → TMP → 工具箱`）。NSStatusBar 把新图标插到最左，故创建按编号逆序：`StatusHelperHost.launchAll()` 倒序拉起 `IndicatorKind.allCases.reversed()`（TMP→RAM→GPU→CPU）；宿主独立图标的创建时机由 `ToolboxAppDelegate.hostIconCreationDelay()` 按编号动态推导——host 最小编号 < helper 最小编号则延迟到 helper 入栏后（晚建排左），大于则立即建（早建排右）。**用户把某模块改编号（如 #01→#08）时顺序自动跟随，无需改调度代码**：模块实现 `StatusHelperProvider`（提供 `helperIndicatorCount`）即可参与推导。⚠️ `autosaveName` 一旦记住位置，创建顺序即失效，届时以 ⌘ 拖动的实际位置为准——创建顺序只决定首次。
- **主 App 侧管理**：`App/StatusHelperHost.swift` 负责用 `Process` 拉起/回收四个 helper。**必须用 Process，不能用 `NSWorkspace.openApplication`**——后者启动嵌在主 App bundle 内的 helper 会干扰主 App 生命周期（实测主 App 启动 ~1s 后被系统杀掉）。
  - **开关「关→开」补拉**（2026-12-11 用户定）：helper 进程若已死（崩溃 / 被系统回收 / 手动 kill），图标随进程消失，此时开关切换只写 plist 无人读取。宿主按 `IndicatorKind` 记录进程表（`processes`）与上次开关值（`lastVisibility`），在 `syncVisibility()` 检测到某指标从关→开且对应进程 `isRunning != true` 时调用 `launch(kind)` 重新拉起。先写 plist 再补拉，新进程第一帧读到 true 不闪烁；首次同步（`lastVisibility[kind] == nil`）不补拉，避免破坏首次倒序。只在此刻检查、不做定时巡检——保留「手动 kill 进程以隐藏」的能力。
- **开关与 GPU 平均次数联动走 plist 文件，不用 App Group**：本机自签名（无 team ID）下 App Group 容器不生效，`UserDefaults(suiteName:)` 静默退回各自标准域，helper 读不到主 App 的值。真相源是 `~/Library/Application Support/MacToolbox/status-visibility.plist`：`StatusBridge.writeAll()` 写四个开关 + `systemMonitorGPUAverage`，`StatusBridge.isEnabled()` / `gpuAverageCount()` 读。helper 每 5 秒读一次可见性（四项统一 5s；开关响应最多慢 5 秒，换掉原来 30fps 每帧读文件的耗电），GPU helper 每次采样读一次次数；偏好键字面值不变（铁律）。
- **⚠️ 读开关必须逐项 `as? NSNumber` + `.boolValue`，禁止整体 `as? [String: Bool]`（2026-12-14 用户报「#07-1 关开后图标不恢复」，根因即此）**：plist 混有整数 `systemMonitorGPUAverage=3`，`(NSDictionary as? [String: Bool])` 会因这一项整体失败 → guard 走默认 `true` → helper 永远认为开关开着。表现：运行中开→关图标不消失、关→开也不变化，图标卡死；但主 App 重启后 `applyVisibility` 靠 plist 能正确显隐，所以重启看似「正常」、极易误判成 isVisible 的问题。已验证 `NSStatusItem.isVisible=false→true` 在独立进程能恢复图标，显隐机制本身没问题，别去改动画 / timer / launch。逐项读 NSNumber 后双向开关都恢复。
- **⚠️ 自激循环坑**：`StatusHelperHost` 监听 `UserDefaults.didChangeNotification` 同步 plist；早期版本无条件写 group 域导致 didChange 自激循环、主线程卡死被 watchdog 杀（主 App 启动 ~1s 后消失且无 willTerminate）。现在写文件不触发 didChange，已消除。若以后改回写 UserDefaults，务必幂等（只在不同才写）。
- **点击 helper 图标**：`HelperClickView` 左/右键发 `DistributedNotification`（name `StatusBridge.openSettingsNotification`，object = tabIndex 字符串），主 App 在 `ToolboxAppDelegate.statusIconOpenSettings(_:)` 里写 `settingsTab.07` 并弹 #07 设置浮窗。**不要对已运行的主 App 调 `NSWorkspace.launchApplication`**——它会触发 `applicationShouldHandleReopen` 再弹一次「Mac 工具箱设置」大窗，一次点击两个窗（2026-12-11 实测）。只在主 App 进程不存在（崩溃留下孤儿 helper）时才拉起，并延迟 1s 等通知观察器注册后再发。
- **build.sh 交互**：退出旧实例时按 `pgrep -f "StatusHelper-"` 取 PID 逐个 kill（不按 bundle ID——helper 命令行是二进制路径，含中文「Mac 工具箱」，pkill -f 匹配不稳）。
- **呈现层短动画（2026-12-11 定为「目标锁定 + 定时长缓动」）**：helper 的低频轮询只做两件事——读开关、比较采样值是否变化；**静止时零位图重绘**。**四项轮询统一 5s（2026-12-11 用户从 1s 一路拉长到 5s，进一步降低轮询频率省电；开关显隐响应也随之为最多 5 秒）**。底层采样由这个 tick 驱动，所以 CPU / GPU / 内存 / 温度的实际采样频率也一同降到每 5 秒一次。数值变化超过阈值（CPU 2%、GPU 2%、内存 0.8%、温度压力率 0.004 ≈ 平均温度 0.4°C）才启动一次过渡：
  - **目标锁定（铁律）**：`beginDisplayAnimation()` 内采一次 `snapshot()` 锁定为 `animationTo`，同时记下当前呈现值 `animationFrom`，返回起点；helper **必须先画起点、再逐帧过渡**，绝不先画目标——先画目标再插值回起点就是「一进一退的抽搐」（2026-12-11 用户反馈，专业表述＝目标值漂移）。
  - **动画期间绝不调用 `snapshot()`**：`displaySnapshot()` 只对锁定的起止值做 smoothstep（`t*t*(3-2t)`）缓动，固定 `displayFrames = 5` 帧 × 0.1s = 0.5s；第 5 帧 `t=1` 精确等于目标并清除锁定，不需额外的 `settleDisplay()` 对齐。旧实现每帧重采样导致目标漂移，已废弃。
  - **底层节奏随轮询**：四项采样都在 tick 里触发，轮询 5s → 采样也 5s 一次（`cacheWindow=0.4` / `gpuCacheWindow=1.0` / `tempInterval=1.0` 这些去抖上限都没变、只是不再成为瓶颈）；压力等级离散不插值。⚠️ GPU「3 次平均」现在等于最近 3 轮 ≈ 15 秒，不再是 3 秒；排行弹窗自己的 5s 采样不受图标轮询影响。
  - **为什么改**：四个 helper 原以 30fps 常驻重绘（合计 120 次/秒位图绘制），实测四进程合计 2332 mJ / 12s，是企业微信主进程（119 mJ）的约 20 倍。改事件驱动后四进程合计 296 mJ / 12s（约 -87%），工具箱整体已到企业微信同一量级。⚠️ 活动监视器「12 小时电源」是滚动 12 小时窗口，改造后不会立刻回落，需等旧数据滚出。
- **⚠️ 前景色**用按钮 `effectiveAppearance`（`RingIcon.foreground(for:)`），不用 `NSApp.effectiveAppearance`：浅色模式 + 深色壁纸时菜单栏变暗，用 labelColor 会画黑字导致隐形。

## 3. 采集口径（`SystemMetrics.swift`）

- `SystemMetrics` 有 `focus: IndicatorKind?`：主 App 的 shared 采全部；四个独立 helper 各自 `SystemMetrics(focus: kind)` 只采自己那一项（温度 helper 才后台扫温度，其他三个不扫）。CPU / 内存用 0.4s 去抖窗口、GPU 用 `gpuCacheWindow = 1.0` 去抖——这些都只是上限；**实际采样频率由 helper 的 5s 轮询驱动**，三项都是每 5 秒采一次，GPU 的 3 次平均池因此等于最近约 15 秒。
- **CPU**：`host_processor_info(PROCESSOR_CPU_LOAD_INFO)`，所有核的 user+system+nice 之和 / 全部 tick；第一次调用无基准返回 0，靠 `&-` 防溢出。
- **GPU**：遍历全部 `IOAccelerator` 条目，读 `PerformanceStatistics` 的 `Device Utilization %`（老机型回退 `GPU Activity(%)`），除以 100，取峰值。Apple Silicon 空闲基线约 48–50%（4K 输出更高），压测后十几秒回落——**是真实现象，别改成 IOReport**（其 GPU UT 通道读数恒 0 / 非法，实测不可用）。显示值再取最近 **N 次**原始读数的平均（默认 N=3，即最近 3 秒；设置页可在 1–10 次间改），`SystemMetrics.gpuSamples` 保留滑动窗口；第 3 次起是完整 3 秒滚动平均，前两次按已有样本显示、不让图标空着。次数从共享 plist 读，下轮采样生效。
- **内存**：`host_statistics64` + `sysctl hw.memsize`。环长 B = (active+wired+compressed)/total（≈活动监视器「已用内存」）；尾段 = C − B，C = (total−free−inactive−speculative)/total。颜色取 `sysctl kern.memorystatus_vm_pressure_level`（1/2/4）。free 常年接近 0，**绝不能用 (total−free)/total**（永远 99%）。
- **温度**（#07-4）：Apple Silicon **无公开温度 API**，走 IOHID 温度传感器——`IOHIDEventSystemClient` 匹配 `PrimaryUsagePage=0xff00 / PrimaryUsage=0x05`，遍历 service 读 `IOHIDServiceClientCopyEvent(type=15)` 的 `IOHIDEventGetFloatValue(field=15<<16)` 取每个节点温度。`sampleTemperature()` 返回**完整温度数组**（传感器顺序、剔除 ≤0 无效值），`tempMin/tempMax` 由数组求极值得到；`Snapshot.tempPressure`（E 方案）= 数组之和 /（count × 100）= 平均温度 / 100，N 动态取 `temps.count`。M4 有 40 节点，空闲 31–52°C。公开 SDK 无头文件，用 `@_silgen_name` 声明（`CFRelease` 也要自己声明）。**全扫约 42ms，必须后台队列**：`tempQueue.async` 每秒一次，主线程只读缓存，采集期间沿用上一轮值（用户拍板：发起 1s 不变、延迟数据延续到下一周期）。别改主线程同步读。

## 4. 绘制（`RingIcon.swift`）

- 18×18pt，`@2x` 位图手绘（`NSBitmapImageRep`），环半径 7.5pt、线宽 2pt、起始角 90° 顺时针。
- 轨道 = 前景色 22% 透明；主弧 = 压力色 / 温度色；尾段 = 前景色（内存用）；中间标签 = 窄体 6pt semibold compressed（"RAM" 宽 10.1pt；温度用 "TMP"）。
- **#07-4 温度双环（2026-12-12 用户定，E 方案增强）**：`RingIcon.makeTemperatureWithPeak(label:"TMP", pressure: s.tempPressure, peak: s.tempMax/100, color: 按平均温阈值, foreground)`。**双层同心圆弧叠加**：底层 = 最高温环，`fraction = tempMax / 100`，用 `foreground`（不透明），先画、位于 z 轴下一层；上层 = 平均温压力率环，`fraction = tempPressure = temps 之和/(count×100) = 平均温度/100`，按绝对温度阈值着色，后画盖住底层前半段。平均温 ≤ 最高温，所以底层尾部露出一段，即「单点峰值超出整体平均」的部分——用户要的是「看整体压力的同时顺便看到最高温」。**颜色是中性色不是彩色**：峰值环用 `foreground`（深色菜单栏→白、浅色→黑），刻意与上层彩色（绿/橙/红）区分；必须跟随 `effectiveAppearance`，不要用纯 `.white`——浅色菜单栏上会隐形（同前景色铁律）。
  - **变化检测**：`changed` 的 `.temp` 阈值同时看平均压力率与最高温——`abs(tempPressure) > 0.004` 或 `abs(tempMax) > 0.4`（都是 0.4℃ 精度），任一超限才重绘。
  - **回退**：叠加环旧代码 `makeTemperatureArcs` + `rankColor` 仍在 `RingIcon.swift` 未调用，E 方案单环则是 `RingIcon.make(fraction: tempPressure)`。若要回退其中一层，改 `StatusHelperDelegate.draw` 的 `.temp` 分支 + `changed` 阈值即可。
  - **画法演进（别重复踩）**：双环之前是 E 方案「压力率单圆环」（2026-12-11），再往前历经「40 段首尾相接各占一格」（用户否）→「同起点按绝对温度定弧长 + 降序叠加 + 排名色标橙白」。更早的「最低温主弧 + 白尾段」「每段自身沿弧渐变」「每段按绝对温度取色」同样废弃。
  - 温度数组在 `DisplayState.temps` 里逐点参与 5 帧插值，`tempPressure` 由插值后的数组算出；`tempMax` 也逐帧插值，两层环过渡都平滑。实测平均温 30–60℃、压力率 0.3–0.6，而最高温更高，底层尾段因此可见——这正是加双环的原因（单环恒绿半满、区分度低）。
- `image.isTemplate = false`（彩色图标，系统不接管着色）。

## 5. 已知取舍

- 尾段（C−B）平时约 3% 弧长（1–2pt），用户已确认接受"看不见也没关系"。
- 不做 tooltip 数值显示（中间只有标签，数值靠环目测）。
- GPU / 内存 / CPU / 温度阈值（温度 < 60 绿 / 60–80 橙 / > 80 红）都是用户拍板值，不要自行调整。
- 温度环当前是「双环」（2026-12-12 用户定）：上层彩色 = 平均温压力率（整体热压力），底层中性色 = 最高温 / 100（单点峰值），阈值仍是温度 < 60 绿 / 60–80 橙 / > 80 红（按平均温着色）。若用户试后不满意：回退到 E 方案单环把 `.temp` 分支换成 `RingIcon.make(fraction: tempPressure)`、`changed` 只留压力率阈值；再回退到叠加环则换 `makeTemperatureArcs`、`changed` 用 `abs(tempMax) > 0.4`。不要退回三色「红白绿」或「首尾相接各占一格」等更早画法。
- 设置面板用户要求极简：每页只有一个「启用」标签 + 开关，不要加说明段 / GroupBox / 阈值文字；GPU 页例外地多一行用户明确要求的「取最近 N 次」输入，仍不要加说明段。

## 6. 左键排行榜（`ProcessRanking.swift` / `RankingView.swift`）

- **入口**：左键点圆环 → helper 自己弹排行详情 **popover**（`RankingPopoverController`，相对菜单栏按钮弹出；无标题栏 / 关闭按钮；重复点同一图标 toggle 关闭）；关闭即停采样；右键仍走分布式通知进主 App 的 #07 设置。不要再把左键接回 `launchApplication`，那会重复弹窗。_popover 化于 2026-12-11 用户定_。
  - **⚠️ 点外部关闭必须靠全局鼠标监听，不能只靠 `.transient`（2026-12-11 用户反馈补）**：菜单栏 helper 是 accessory App（无主窗口、永不激活），`.transient` 的「点外部自动关闭」依赖常规 App 的激活状态切换，在 accessory 上不可靠——点其他 App / 桌面不会关。解法：`popover.show()` 后用 `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])` 监听本 App 之外的点击，触发即 `popover.close()`（回主线程）；`popoverDidClose` 里 `removeMonitor` 并停采样，`deinit` 再兜底移除。global monitor 只收别的 App 的点击，点自己 popover / 菜单栏按钮走 local 分发不触发，不会误关自己。`.transient` 仍保留作常规补充。
  - **⚠️ 跨进程互斥（2026-12-11 用户反馈补）**：四个 helper 是独立进程、各持一个 popover，`.transient` 只响应普通「点外部」，**点另一个进程的菜单栏图标不算点外部**，导致 A 开着时点 B，A 不自动关。解法：弹出前 `DistributedNotificationCenter` 广播 `StatusBridge.closeRankingNotification`（object = 发起方 `kind.rawValue`），其他 helper 的 `RankingPopoverController` 监听后 `popover.close()`（连带 `popoverDidClose` 停采样）；object 等于自己 kind 时过滤，避免自关。监听注册用 `queue: .main`（close 必须在主线程），`deinit` 移除 observer。不要退回只靠 `.transient`。
- **数据源**：`proc_listpids` + `proc_pidinfo(PROC_PIDTASKINFO)`（CPU/内存）+ `proc_pid_rusage(RUSAGE_INFO_V6)` 的 `ri_energy_nj`（能耗），无 root、无 TCC 授权。按 bundle ID 聚合（读不到路径时退回进程名），Top 10、每 5 秒刷新（2026-12-11 用户嫌 1 秒太快改）。
  - **#07-1 CPU**：`pti_total_user + pti_total_system` 的 1 秒差值 / `mach_absolute_time` 差值。⚠️ **Apple Silicon 上这是 Mach tick 不是纳秒**（实测 timebase=125/3≈41.7），但占用率是**比值**（分子分母同为 tick），timebase 自动抵消，**不要乘 timebase 也不要除 1e9**——2026-12-11 曾误加 `/1e9` 导致占用率缩小约 1e9 倍。只有把 tick 当"秒"展示时才需 `mach_timebase_info` 转换。
  - **#07-3 内存**：`pti_resident_size`（常驻集）当前值，按 App 求和。口径与旧 `ri_phys_footprint` 略异，数值通常略小。
  - **#07-4 温度**：窗口标题「能耗影响排行」。`ri_energy_nj` 是内核 per-process CPU 硬件 DPE counter 估算（纳焦），**与活动监视器 Energy Impact / 12 hr Power 同源**（但活动监视器 0–100 相对值算法未公开且综合 CPU/GPU/磁盘/网络，第三方拿不到完全相同的数）。取纳焦差值累计进 72 个 10 分钟桶（最多 12 小时），归一化成 0–100 相对值（最高 App = 100）。自启动起算、不落盘，helper 重启清零。不要写成真实功耗 / 瓦时。
  - **#07-2 GPU**：没有按进程的 GPU 数据源，按用户选择做**最近 30 个点（5 秒/点 = 2.5 分钟）整机利用率趋势曲线**，不做假排行。
- 排行详情用 SwiftUI + `NSPopover` 承载，helper 构建需链 SwiftUI 并编译 `ProcessRanking.swift` / `RankingView.swift`。采样在 `DispatchQueue(label:"toolbox.ranking", qos:.utility)`，发布回主线程。popover 关闭走 `NSPopoverDelegate.popoverDidClose` 停采样（旧版靠 `NSWindowDelegate.windowWillClose`，popover 化后不再有 window）。
- ⚠️ **`proc_pid_rusage` 调用方式（血泪坑，2026-12-11 两次踩）**：`rusage_info_t` 是 `void *`，必须 `withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }`，让内核写入 464 字节结构体本体。**绝不能**写成 `var raw: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(infoPointer); proc_pid_rusage(pid, flavor, &raw)`——那样内核把 464 字节写进 8 字节栈变量 → 栈溢出 → `__stack_chk_fail` → SIGABRT → helper 进程被杀、**左键点 CPU/RAM/TMP 图标后图标消失**（08:36 三份 StatusHelper 崩溃报告即此因）。正确写法实测遍历全部 PID EXIT=0、499 个读到能耗，成功率与 `proc_pidinfo` 一致（article: nosleeplab.com/notes/per-app-power-apple-silicon-mach-ticks-ri-energy-nj）。曾误判为"macOS 27 禁止跨进程读"而降级成 CPU 近似，已纠正。
- **测试提示**：两个 API 在命令行工具里都可直接验证（需 `dangerouslyDisableSandbox`）；pid 1 会 EPERM，属正常。`proc_pid_rusage` 与 `proc_pidinfo` 在实测中成功 PID 集基本一致。
