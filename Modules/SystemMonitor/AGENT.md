# AGENT.md — #07 系统监控模块

本文件是 `Modules/SystemMonitor/` 的模块级协作约定，修改前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "07"`、`name = "系统监控"`、`symbol = "gauge.medium"`、`kind = "feature"`、`moduleClass = "SystemMonitorModule"`。
- 源文件：`IndicatorKind.swift`（指标定义与共享设置键）、`SystemMonitorModule.swift`（模块类 + 四个动态 `statusItemSpecs`）、`StatusIconEngine.swift`（主 App 内图标引擎）、`SystemMetrics.swift`（四项采集）、`RingIcon.swift`（圆环绘制）、`SystemMonitorSettings.swift`（四选项卡设置面板）、`ProcessRanking.swift` / `RankingView.swift`（左键排行弹窗）。
- 编号 #07 曾属于 HomePodConnect（2026-12-04 移除），2026-12-10 用户决定**复用**给本模块（推翻「主编号不复用」旧约定）。
- **四个子功能**（2026-12-11 用户要求正式拆分，便于按 `#07-N` 沟通；编号 = 设置面板选项卡顺序）：
  - **#07-1** CPU 占用率（偏好键 `systemMonitorCPU`，图标标签 `CPU`）
  - **#07-2** GPU 占用率（`systemMonitorGPU`，`GPU`）
  - **#07-3** 内存压力（`systemMonitorRAM`，`RAM`）
  - **#07-4** 芯片温度（`systemMonitorTemp`，`TMP`）
  - 设置面板 `SystemMonitorSettings.swift` 与 #01 / #02 一样用 `TabView` 分四个选项卡（页签 `1. CPU / 2. GPU / 3. 内存 / 4. 温度`，选中页存 `settingsTab.07`），每页只有一个「启用」标签 + 开关，GPU 页另有一行「取最近 N 次」（默认 3，范围 1–10）。偏好键不含编号，子功能增删不影响已存设置。

## 2. 四个图标 = 主 App 的动态 StatusItemSpec（2026-12-24 重构）

- **从 helper → 主 App 多图标 → 单图标复合视图**：2026-12-11 为各自 ⌘ 拖动排序拆成四个 helper；2026-12-24 用户要求「拼成一组、不让其他图标插入」，先选 A（收回主 App 但仍各建一个 NSStatusItem），实测虽不再有外部图标插入，**⌘ 拖动时 6 个图标仍能各自分开移动**。于是当天改为 **B**：全部子项（#01 复位 + 四圆环 + 主图标）装进**唯一一个 NSStatusItem 的 `MenuBarGroupView` 复合视图**，系统只看到一个菜单栏项，⌘ 拖动必然整组移动、其他图标绝无可能插入；代价是**不能再各自 ⌘ 拖动排序**，四环各自显隐、左键排行、右键设置页全部保留。
- **接入方式**：`SystemMonitorModule` 声明 `[.settings, .statusItem, .lifecycle]`，用 `statusItemSpecs` 为 `IndicatorKind.allCases` 各建一个 `StatusItemSpec`：`enabledKey = kind.preferenceKey`、`imageProvider` 从 `StatusIconEngine.shared.image(for:appearance:)` 取缓存图像、`changeNotification = .systemMonitorIconsDidChange`、`onAnchorClick` 弹排行、`onRightClick` 写 `settingsTab.07` 并弹 #07 设置、`accessibilityLabel = kind.label`。宿主 `StatusItemManager` 统一创建、按 `UserDefaults.didChangeNotification` 显隐、按图像变化通知走轻量 `tickDynamic` 只换图（图像未变直接跳过赋值）。
- **成组顺序与事件分发（铁律）**：`StatusItemManager.refreshAll()` 把全部 `statusItemSpecs` 按模块编号升序展平，末尾追加主图标，交给 `MenuBarGroupView.update`，得到 `窗口复位(#01-2) → CPU → GPU → RAM → TMP → 工具箱`，每格 26pt，并设 `item.length = totalWidth`。唯一 NSStatusItem 的 `autosaveName = com.example.mactoolbox.statusitem.group`。⚠️ **NSStatusBarButton 会把 subview 的 `event.locationInWindow` 改写成固定点**，不能用 hit-test 区分格子；`MenuBarGroupView` 统一用 `NSEvent.mouseLocation` 换算 slot index 分发左键 / 右键 / hover，⌘ 修饰键时交还 `super` 做整组拖动。前景色用 slotView 自己的 `effectiveAppearance` 染色模板图。
- **开关真相源**：`UserDefaults` 标准域，偏好键字面值不变（`systemMonitorCPU` / `GPU` / `RAM` / `Temp` 与 `systemMonitorGPUAverage`），不再写共享 plist，不再跨进程。`StatusBridge` 只保留 `settingsKey` 与 GPU 平均次数的常量 / 读取。设置页 `@AppStorage` 改动即触发宿主 `didChangeNotification`，图标即时显隐。
- **图标引擎 `StatusIconEngine.swift`**：主 App 内单例，共用一份 `SystemMetrics.shared`（采全部四项），5 秒定时轮询；只对「有变化的圆环」重绘，静止时零位图重绘。图像变化 / 动画帧时由引擎主动 post `.systemMonitorIconsDidChange` 推送宿主刷新（`StatusItemSpec.changeNotification`），宿主不再 0.1s 定时轮询；`refreshInterval` 为 nil 即纯推送模式。
- **呈现层短动画（「目标锁定 + 定时长缓动」）**：低频轮询只发现数值是否变化；变化超阈值（CPU 2%、GPU 2%、内存 0.8%、温度压力率 0.004 ≈ 平均温度 0.4°C）才启动一次过渡：
  - **目标锁定（铁律）**：`beginDisplayAnimation()` 内采一次 `snapshot()` 锁定 `animationTo`，记当前呈现值 `animationFrom`，返回起点；**必须先画起点、再逐帧过渡**，绝不先画目标——先画目标再插值回起点是「一进一退的抽搐」（目标值漂移）。
  - **动画期间绝不调用 `snapshot()`**：`displaySnapshot()` 只对锁定的起止值做 smoothstep（`t*t*(3-2t)`）缓动，固定 `displayFrames = 5` 帧 × 0.1s = 0.5s；第 5 帧 `t=1` 精确等于目标并清除锁定。旧实现每帧重采样导致目标漂移，已废弃。
  - **底层节奏随轮询**：轮询 5s → CPU / GPU / 内存 / 温度采样也 5s 一次（`cacheWindow=0.4` / `gpuCacheWindow=1.0` / `tempInterval=1.0` 只是去抖上限）；压力等级离散不插值。⚠️ GPU「3 次平均」等于最近 3 轮 ≈ 15 秒；排行弹窗自己的 5s 采样不受图标轮询影响。
  - **为什么改**：曾经 30fps 常驻重绘合计 2332 mJ / 12s，改事件驱动后 296 mJ / 12s（约 -87%）；收回主 App 后又省掉四个 helper 进程的常驻开销。⚠️ 活动监视器「12 小时电源」是滚动窗口，改造后不会立刻回落。
- **⚠️ 前景色**用按钮 `effectiveAppearance`（`RingIcon.foreground(for:)`），不用 `NSApp.effectiveAppearance`：浅色模式 + 深色壁纸时菜单栏变暗，用 labelColor 会画黑字导致隐形。引擎按 `appearance` 缓存当前图像，外观变化时强制重绘一帧。
- **build.sh 升级清理**：helper 源码 / 编译 / 签名 / 宿主进程管理已全部删除；仅保留一段 `pgrep -f "StatusHelper-"` 杀旧进程的逻辑，供从旧版本升级上来的用户清掉残留图标进程。新增功能一律走模块 manifest，不再往宿主加编译开关或专属分支。

## 3. 采集口径（`SystemMetrics.swift`）

- `SystemMetrics` 有 `focus: IndicatorKind?`：收回主 App 后统一用 `SystemMetrics.shared`（focus = nil，采全部四项）。CPU / 内存用 0.4s 去抖窗口、GPU 用 `gpuCacheWindow = 1.0` 去抖——这些都只是上限；**实际采样频率由引擎的 5s 轮询驱动**，三项都是每 5 秒采一次，GPU 的 3 次平均池因此等于最近约 15 秒。
- **CPU**：`host_processor_info(PROCESSOR_CPU_LOAD_INFO)`，所有核的 user+system+nice 之和 / 全部 tick；第一次调用无基准返回 0，靠 `&-` 防溢出。
- **GPU**：遍历全部 `IOAccelerator` 条目，读 `PerformanceStatistics` 的 `Device Utilization %`（老机型回退 `GPU Activity(%)`），除以 100，取峰值。Apple Silicon 空闲基线约 48–50%（4K 输出更高），压测后十几秒回落——**是真实现象，别改成 IOReport**（其 GPU UT 通道读数恒 0 / 非法，实测不可用）。显示值再取最近 **N 次**原始读数的平均（默认 N=3，即最近约 15 秒；设置页可在 1–10 次间改），`SystemMetrics.gpuSamples` 保留滑动窗口；凑够 N 次后滚动，前几次按已有样本显示、不让图标空着。次数从 `UserDefaults` 读，下轮采样生效。
- **内存**：`host_statistics64` + `sysctl hw.memsize`。环长 B = (active+wired+compressed)/total（≈活动监视器「已用内存」）；尾段 = C − B，C = (total−free−inactive−speculative)/total。颜色取 `sysctl kern.memorystatus_vm_pressure_level`（1/2/4）。free 常年接近 0，**绝不能用 (total−free)/total**（永远 99%）。
- **温度**（#07-4）：Apple Silicon **无公开温度 API**，走 IOHID 温度传感器——`IOHIDEventSystemClient` 匹配 `PrimaryUsagePage=0xff00 / PrimaryUsage=0x05`，遍历 service 读 `IOHIDServiceClientCopyEvent(type=15)` 的 `IOHIDEventGetFloatValue(field=15<<16)` 取每个节点温度。`sampleTemperature()` 返回**完整温度数组**（传感器顺序、剔除 ≤0 无效值），`tempMin/tempMax` 由数组求极值得到；`Snapshot.tempPressure`（E 方案）= 数组之和 /（count × 100）= 平均温度 / 100，N 动态取 `temps.count`。M4 有 40 节点，空闲 31–52°C。公开 SDK 无头文件，用 `@_silgen_name` 声明（`CFRelease` 也要自己声明）。**全扫约 42ms（复用 IOHID client/services 后约 46ms→40ms，主要耗时在逐节点 `IOHIDServiceClientCopyEvent`），必须后台队列**：`tempQueue.async` 由 5s 采样驱动、`tempInterval=1s` 只是节流上限，主线程只读缓存，采集期间沿用上一轮值。client/services 复用、读数为空时重建；别改主线程同步读。

## 4. 绘制（`RingIcon.swift`）

- 18×18pt，`@2x` 位图手绘（`NSBitmapImageRep`），环半径 7.5pt、线宽 2pt、起始角 90° 顺时针；三种画法共享私有 `render(label:foreground:arcs:)` 画布与 `strokeArc` 工具，只各自决定弧长与颜色。
- 轨道 = 前景色 22% 透明；主弧 = 压力色 / 温度色；尾段 = 前景色（内存用）；中间标签 = 窄体 6pt semibold compressed（"RAM" 宽 10.1pt；温度用 "TMP"）。
- **#07-4 温度双环（2026-12-12 用户定，E 方案增强）**：`RingIcon.makeTemperatureWithPeak(label:"TMP", pressure: s.tempPressure, peak: s.tempMax/100, color: 按平均温阈值, foreground)`。**双层同心圆弧叠加**：底层 = 最高温环，`fraction = tempMax / 100`，用 `foreground`（不透明），先画、位于 z 轴下一层；上层 = 平均温压力率环，`fraction = tempPressure = temps 之和/(count×100) = 平均温度/100`，按绝对温度阈值着色，后画盖住底层前半段。平均温 ≤ 最高温，所以底层尾部露出一段，即「单点峰值超出整体平均」的部分——用户要的是「看整体压力的同时顺便看到最高温」。**颜色是中性色不是彩色**：峰值环用 `foreground`（深色菜单栏→白、浅色→黑），刻意与上层彩色（绿/橙/红）区分；必须跟随 `effectiveAppearance`，不要用纯 `.white`——浅色菜单栏上会隐形（同前景色铁律）。
  - **变化检测**：`changed` 的 `.temp` 阈值同时看平均压力率与最高温——`abs(tempPressure) > 0.004` 或 `abs(tempMax) > 0.4`（都是 0.4℃ 精度），任一超限才重绘。
  - **回退**：叠加环旧代码 `makeTemperatureArcs` + `rankColor` 仍在 `RingIcon.swift` 未调用，E 方案单环则是 `RingIcon.make(fraction: tempPressure)`。若要回退其中一层，改 `StatusIconEngine.draw` 的 `.temp` 分支 + `changed` 阈值即可。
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

- **入口**：左键点圆环 → 主 App 弹排行详情 **popover**（`RankingPopoverController`，由 `StatusIconEngine.toggleRanking` 相对菜单栏按钮弹出；无标题栏 / 关闭按钮；重复点同一图标 toggle 关闭）；关闭即停采样；右键写 `settingsTab.07` 并弹 #07 设置对应页签。_popover 化于 2026-12-11 用户定，2026-12-24 收回主 App_。
  - **⚠️ 点外部关闭必须靠全局鼠标监听，不能只靠 `.transient`**：菜单栏 App 平时是 accessory（无主窗口、永不激活），`.transient` 的「点外部自动关闭」依赖常规 App 的激活状态切换，在 accessory 上不可靠——点其他 App / 桌面不会关。解法：`popover.show()` 后用 `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])` 监听本 App 之外的点击，触发即 `popover.close()`（回主线程）；`popoverDidClose` 里 `removeMonitor` 并停采样，`deinit` 再兜底移除。global monitor 只收别的 App 的点击，点自己 popover / 菜单栏按钮走 local 分发不触发，不会误关自己。`.transient` 仍保留作常规补充。
  - **互斥**：四个圆环同在主 App 进程，`RankingPopoverController` 用 `private weak static var active` 记录当前弹窗，弹出前 `active?.popover.close()`（连带 `popoverDidClose` 停采样），`popoverDidClose` 里清 `active`；不再需要跨进程分布式通知。
- **数据源**：`proc_listpids` + `proc_pidinfo(PROC_PIDTASKINFO)`（CPU/内存）+ `proc_pid_rusage(RUSAGE_INFO_V6)` 的 `ri_energy_nj`（能耗），无 root、无 TCC 授权。按 bundle ID 聚合（读不到路径时退回进程名），Top 10、每 5 秒刷新（2026-12-11 用户嫌 1 秒太快改）。
  - **#07-1 CPU**：`pti_total_user + pti_total_system` 的 1 秒差值 / `mach_absolute_time` 差值。⚠️ **Apple Silicon 上这是 Mach tick 不是纳秒**（实测 timebase=125/3≈41.7），但占用率是**比值**（分子分母同为 tick），timebase 自动抵消，**不要乘 timebase 也不要除 1e9**——2026-12-11 曾误加 `/1e9` 导致占用率缩小约 1e9 倍。只有把 tick 当"秒"展示时才需 `mach_timebase_info` 转换。
  - **#07-3 内存**：`pti_resident_size`（常驻集）当前值，按 App 求和。口径与旧 `ri_phys_footprint` 略异，数值通常略小。
  - **#07-4 温度**：窗口标题「能耗影响排行」。`ri_energy_nj` 是内核 per-process CPU 硬件 DPE counter 估算（纳焦），**与活动监视器 Energy Impact / 12 hr Power 同源**（但活动监视器 0–100 相对值算法未公开且综合 CPU/GPU/磁盘/网络，第三方拿不到完全相同的数）。取纳焦差值累计进 72 个 10 分钟桶（最多 12 小时），归一化成 0–100 相对值（最高 App = 100）。自启动起算、不落盘，主 App 重启清零。不要写成真实功耗 / 瓦时。
  - **#07-2 GPU**：没有按进程的 GPU 数据源，按用户选择做**最近 30 个点（5 秒/点 = 2.5 分钟）整机利用率趋势曲线**，不做假排行。
- 排行详情用 SwiftUI + `NSPopover` 承载，`ProcessRanking.swift` / `RankingView.swift` 已列入 `manifest.json`，随主 App 一起编译。采样在 `DispatchQueue(label:"toolbox.ranking", qos:.utility)`，发布回主线程。popover 关闭走 `NSPopoverDelegate.popoverDidClose` 停采样（旧版靠 `NSWindowDelegate.windowWillClose`，popover 化后不再有 window）。
- ⚠️ **`proc_pid_rusage` 调用方式（血泪坑，2026-12-11 两次踩）**：`rusage_info_t` 是 `void *`，必须 `withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) } }`，让内核写入 464 字节结构体本体。**绝不能**写成 `var raw: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(infoPointer); proc_pid_rusage(pid, flavor, &raw)`——那样内核把 464 字节写进 8 字节栈变量 → 栈溢出 → `__stack_chk_fail` → SIGABRT → 进程被杀、**左键点 CPU/RAM/TMP 图标后图标消失**（历史上三份 StatusHelper 崩溃报告即此因）。正确写法实测遍历全部 PID EXIT=0、499 个读到能耗，成功率与 `proc_pidinfo` 一致（article: nosleeplab.com/notes/per-app-power-apple-silicon-mach-ticks-ri-energy-nj）。曾误判为"macOS 27 禁止跨进程读"而降级成 CPU 近似，已纠正。
- **测试提示**：两个 API 在命令行工具里都可直接验证（需 `dangerouslyDisableSandbox`）；pid 1 会 EPERM，属正常。`proc_pid_rusage` 与 `proc_pidinfo` 在实测中成功 PID 集基本一致。
