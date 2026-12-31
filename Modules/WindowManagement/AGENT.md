# AGENT.md — #01 窗口管理模块

本文件是 `Modules/WindowManagement/` 的模块级协作约定。合并原「自适应居中」(#01-1) 与「复位窗口」(#01-2)。修改前先读完，尤其第 2 节交互边界与第 5 节踩坑清单（原自适应居中的行为约定仍然有效）。

## 1. 身份与接入

- `manifest.json`：`code = "01"`、`name = "窗口管理"`、`symbol = "macwindow"`、`kind = "feature"`、`moduleClass = "WindowManagementModule"`。
- 源文件白名单：`AdaptiveCenterManager.swift`、`AdaptiveCenterSettings.swift`、`ReopenRealignment.swift`、`WindowResetSettings.swift`、`WindowManagementModule.swift`。共用窗口逻辑在 `Modules/Core/WindowManager.swift`。
- 子功能：**#01-1 自适应居中**、**#01-2 复位窗口**、**#01-3 激活对齐**。子编号在**设置页标签前缀**里显示（2026-12-07 用户要求：`1.自适应居中` / `2.复位窗口`，编号与名称用点号分隔，用真实子编号；#01-3 激活对齐是复位窗口页内的开关，无独立标签）；菜单与其它 UI 仍只显示 `#01`，不影响 `code` / 排序 / 偏好键。
- 模块类 `WindowManagementModule`：
  - `capabilities = [.menu, .settings, .lifecycle, .statusItem]`。独立复位图标现在属于本模块，由宿主按 `.statusItem` 统一管理。
  - `menuSpec`：两段带子编号，各一个开关。**勾选状态必须走 `item.state = .on/.off`**，禁止手打 `✓`。#01-1 点击同时写偏好、调 `AdaptiveCenterManager.setEnabled`、发 `.toolboxAdaptiveCenterDidChange`；#01-2 只切 `Preferences.setWindowReset`。每次打开菜单重建。
  - `settingsSpec`：`WindowManagementSettings()`，用 `TabView` 分别承载 `AdaptiveCenterSettings()` / `WindowResetSettings()`（命令行 swiftc 无 `@State` 宏，不引入自定义选择状态）。
  - `lifecycleSpec`：`start` 按 `Preferences.adaptiveCenter` 调 `setEnabled`，`stop` 时 `setEnabled(false)`。
  - 四个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- #01-1 的开关真相是 `Preferences.adaptiveCenter`，#01-2 是 `Preferences.windowReset`；两处偏好与设置面板 Toggle 保持同步。

## 2. 交互边界（不要越界）

- 下拉菜单里的 #01-2 是「开关」，不是复位动作本身；复位动作仍只由菜单栏独立 `macwindow` 图标承担，菜单里不重复放按钮。
- 图标显隐由 `StatusItemSpec` 声明式驱动（`enabledKey = Preferences.windowResetKey`），模块内不要自己 new `NSStatusItem`。
- #01-1 设置面板的 Toggle 用自定义 `Binding`，setter 里三件事缺一不可：写 `adaptiveCenter`、`setEnabled(v)`、发通知。
- 震动「测试震动」按钮调 `AdaptiveCenterManager.shared.testHaptic()`，文案说明 Force Touch 限制。

## 3. 设置面板（`AdaptiveCenterSettings.swift`）

| 分组 | 项目 | 键 / 默认值 | 说明 |
| --- | --- | --- | --- |
| 开关 | 自适应居中 Toggle | `adaptiveCenterKey` / `true` | 首次激活/跨屏居中；进/出磁吸各震动一下 |
| 磁吸与反馈（仅开启时显示） | 磁吸范围 | `snapRatioPercentKey` / `8` | 中心磁吸范围占可见区宽/高百分比，1~20 |
| 磁吸与反馈 | 震动强度 | `hapticStrengthKey` / `.light`(0) | 轻/中/强 = 0/1/2，**默认轻** |
| 磁吸与反馈 | 测试震动按钮 | — | 固定中档验证本机触控板 |
| 例外 | 忽略自适应居中的窗口面积 | `ignoreAdaptiveCenterAreaKey` / `240000` | ≤ 此值跳过；0 = 不启用 |
| 例外 | 忽略复位的窗口面积 | `ignoreResetAreaKey` / `240000` | **只约束自动复位（#01-3）**：≤ 此值不自动对齐；0 = 不启用。手动点复位按钮（#01-2）不受此限制（2026-12-11） |
| 例外 | 忽略的 App | `IgnoredAppsSection(feature: .adaptiveCenter)` | 列表优先于面积规则 |

- 数值输入用 Core 的 `integerFormatter` / `NumberRow`。

## 4. 核心算法（`AdaptiveCenterManager.swift`，约 1000 行，改动成本最高）

常驻服务，`setEnabled` 开关；开启时起单次自续 Timer（交互/待办期间 0.1s 快轮询，空闲降到 1s 心跳，`idlePollInterval=1s`、`fastPollHold=2s`）+ 全局鼠标监听（按下/拖动/抬起都会把轮询拉回快节奏并刷新 `lastInteractionAt`）+ 应用激活通知 + 屏幕参数变化通知；关闭时全部拆除并 `clearState()`。关键常量：`pollInterval=0.1s`（2026-12-10 由 0.06s 调大）、`centerTolerance=2`、`manualMoveTolerance=12`、`verticalCompensationDivisor=6`、`edgeAnimationQuietPeriod=0.35s`、`dragSessionTimeout=5s`、`releaseGrace=0.1s`、`edgeFillStableThreshold=3`、`hapticBoundaryCooldown=0.15s`、`emptyFocusGrace=5`、`edgeGestureValidFor=1.5s`（边缘手势有效期）、`edgeGrabTolerance=10`（边缘抓取容差 pt）。

九条核心行为（改前务必理解，都是踩坑后固化的）：

**职责边界（#01-1 vs #01-2，不可回退）**：#01-1 自适应居中**只写 `AXPosition`，永远不写 `AXSize`** —— 窗口的尺寸、拉伸、铺满、复位全部是 #01-2 复位窗口的职责。任何"把窗口拉到某个宽度/高度"的逻辑都不得放进本模块。
**手动复位绕过面积门槛（2026-12-11 用户要求，不可回退）**：`WindowManager.adjustCurrentWindow()`（菜单栏复位按钮的唯一入口）**不再因窗口面积小跳过**——即使小于「忽略复位的窗口面积」阈值、没触发自动复位，手动点按钮也走完整复位流程。唯一跳过条件是 App 模式记录为「忽略」，另有「与屏幕等大的桌面窗口」保护仍在。该面积阈值因此**只约束自动复位（#01-3 激活对齐，见 `ReopenRealignment`）**。理由：手动点击是明确意图，面积门槛本为挡自动路径上的系统小浮层 / 调度中心缩略窗，不该拦用户主动操作。
**固定宽度窗口完全不参与（2026-12-08）**：`Preferences.isHorizontallyFixed(bundleID)`（结论由 #01-2 按轴探测缓存）为真的窗口，poll 只 `commit` 状态、**不写任何几何**——不首次居中、不跨屏居中、不磁吸、不补偿。理由：固定宽度的工具 / 面板窗（设置 App 实录）居中毫无意义，动它一下用户看到的就是「打开时多余地往左飘一下」。#01-1 不能自己探测（探测要写 `AXSize`），只能共享 #01-2 的结论。

1. **首次激活居中**：每窗口一份 `WindowRecord`，`userPositioned=false` 才居中；用户手动挪离中心后不再因激活居中，拖回中心/吸附后恢复；窗口销毁重新打开视为新的首次。记录用 `CFEqual` 匹配 AX 元素（同一窗口每次取到的实例可能不同）。
2. **跨屏**：拖动中一律不写位置，挂起 `pendingCrossScreen`；**等光标松开 + 稳定期后**才用最终帧居中；拖回原屏则尊重用户摆位。
3. **拖边拉伸「对边联动」**：用户按住鼠标拖窗口四条边时，对边同步反向移动（等价 Option 拉伸）。**门禁：只有窗口位于屏幕正中心（±2pt，`wasCentered`）才联动**，锚点锁屏幕可见区中心；窗口被拖到左/右/上/下等偏侧位置后拖边退化为普通拉伸（只有被拖那条边动）。
   - ⚠️ 2026-12-08 曾把门禁放宽为 `wasCentered || userEdgeResizing`（`isPointerHeld && (isResizing || sizeChanged)`），让偏侧窗口也能联动（锚点锁按下那一刻的窗口自身中心 `resizeAnchor`）。**2026-12-10 按用户决定撤销该放宽**：窗口没吸附在中心时通常是分屏 / 自由调尺寸的意图，对边联动会妨碍调到理想位置。门禁收紧回 `wasCentered`，`resizeAnchor` 及其赋值已一并删除，勿再恢复。
   - 自动拉伸（系统双击边缘顶到头、App 自己改尺寸）没有鼠标按住，同样只在居中时补偿。
   - 第三条件保留 `userEdgeResizing` 仅为居中窗口「尺寸刚变、`isResizing` 还没更新」那一拍兜底，避免锚点被偏掉的帧带歪；不改变"偏侧不联动"的结论。
   - 锚点**必须一次捕获**，不能逐轮用 `lastFrame` 重算：垂直补偿每 6 轮才写一次 y，未写的那几轮高度在变、帧中心跟着漂，逐轮重锚会把漂移固化，中心一路上跑。
   - 水平每轮补偿，**垂直每 6 轮（≈600ms）一次**，且某端贴边时该轮不写 y（体验与系统动画的取舍）。
4. **磁吸震动**：拖动窗口**穿越**磁吸边界（进/出都触发一次），与是否居中/锁定/用户定位无关；拉伸窗口（`updateSnapZone` 里尺寸变了）不触发；模糊系统浮层与过小窗口不触发。
5. **系统浮层完全排除**：控制中心/通知中心/Spotlight/Siri/菜单栏菜单/**空格预览文件的 Quick Look 面板**等——三层识别（显式名单 `excludedBundleIDs`/`excludedAppNames` + 系统自带非 Dock 常驻进程 + `WindowManager.isSystemOverlay(window)` 统一判据：`AXSystemDialog` / `Quick Look` 子角色、quicklook 进程、Finder 下 `AXMain=false` 的窗口），并在**取窗口之前**判系统级 AX 焦点（`isExcludedFocusedApp`），否则浮层切换瞬间读不到窗口会绕过排除、把原窗口误判为首次激活。Quick Look 面板实测归属 `com.apple.finder`、`subrole="Quick Look"`、`title="快速查看"`、`AXMain=false`，尺寸随图片比例变化（470×891 / 732×891 / 1304×763），必须与 #01-3 共用同一判据排除，否则会被误当成 Finder 用户布局触发复位并污染 `effectiveFrame.1.com.apple.finder`（2026-12-22）。
6. **松手判定**：全局鼠标事件（down/dragged/up）为主 + `NSEvent.pressedMouseButtons` 硬件左键状态兜底（`isPointerHeld`），避免系统级拖移丢失 down/up 时提前居中。
7. **忽略 App 优先于面积**：`trackingRule` 三态 `.skip`（列表勾了居中→透明跳过）/ `.listed`（列表未勾→豁免面积规则）/ `.unlisted`（走面积阈值）。阈值用 `WindowManager.isIgnoredByArea(frame, for: .adaptiveCenter)`，与 #01-2 的阈值各自独立。
   - ⚠️ `.listed` = 在列表里但**没勾**居中 = **正常参与**居中，只是豁免面积规则。把 App 加入「例外列表」并不等于忽略它 —— 只有勾了对应功能的复选框才忽略。
8. **系统边缘动画会话内整轮不写几何**：双击边缘后系统自跑的动画期间（松手 + 尺寸在变，宽/高任一），`edgeAnimationQuietPeriod=0.35s` 把全程串成会话，**整轮 return**，否则磁吸吸附/居中/水平补偿任一都会把动画拽住（横向尤其明显）。用户按住鼠标拉伸不受门禁影响。
9. **首次激活只平移居中，不改尺寸**：优先级是「先居中，后自动对齐宽度」。窗口刚出现时系统常把它摆到一侧，此时只 `moveToCenter`；宽度对齐交给用户显式复位（#01-2），台前调度挤偏留下的缝隙同理。

**已移除的两条"写尺寸"路径（曾经造成"窗口被拉到最宽/上下顶到头"，禁止恢复）**：
- ~~贴边补齐~~：双击边缘后检测单侧贴边 + 手势 + 帧稳定，把另一端拉到对侧边缘（写 `AXSize`）。它把"鼠标在窗口边缘按下"（例如点设置面板靠右的「移除」按钮）误记成双击手势，导致刚纳入居中的窗口被铺满可见区。**已整体删除**，`WindowManager.setVerticalFill/setHorizontalFill` 一并移除。
- ~~首次激活按记忆模式摆正 / `straightenToRememberedMode`~~：把新窗口拉到记忆模式目标宽度（宽模式 = 整个可见宽度）。

- 本模块一律只写 `AXPosition`。AX 无法拦截系统拖动/拉伸，只能事后补偿，有一个轮询间隔内的短暂位移。

## 5.5 离散居中的平滑推进（2026-12-02 新增）

- **两类居中动作严格区分**：
  - **离散居中**（首次激活 / 跨屏松手 / 磁吸吸附，4 处调用点）→ `smoothMoveToCenter`：瞬间设定目标（保持尺寸、中心对齐锚点），由 `WindowManager.smoothCenter` 的 **PositionChaser** 按「每帧步长」把窗口对齐过去，追上即停、后台归零。步长独立参数 `adaptiveCenterStepPtKey`（默认 **100pt**，范围 0~1000，**0 = 瞬移**），**与 #01-2 的 `animationStepPt`（默认 100pt）完全无关**。「居中动画」独立开关 `adaptiveCenterAnimationKey`（默认开）：关闭后离散居中直接瞬移（`smoothMoveToCenter` 内 setPosition 后返回目标帧，不启动 chaser），#01-1 其余功能不受影响。
  - **拖动/拉伸的跟手补偿**（居中窗口的对边联动式拉伸，锚点 `lockCenter`）→ 仍走瞬移版 `moveToCenter`（每轮轮询直接写位置）。平滑会让窗口滞后鼠标，禁止改成 chaser。
- **PositionChaser 与 #01-2 FrameChaser 是两套独立实例**（`activePositionChaser` vs `activeChaser`）：互不 finish、互不干扰。共享的只有 `makeLowTimeoutWriter`（20ms 低超时写元素）和 `advance` 缓出步进函数（远端全速、只在最后 1/4 步长内按剩余距离 1/2 减速，剩余 ≤1pt 吸附；2026-12-24 收紧收尾区，解决天气 App 宽窄切换中心漂移与尾段磨蹭）。#01-2 另有中心锁定分支 `centerLocked`（中心不变的宽窄切换）：位置由中心推导，走 `linearStep` 线性等速每帧 `chaser.stepPt`（即设置里的步幅 `animationStepPt`，**非硬编码常数**；2026-12-24 修正：曾写死 10pt 导致日志报 step=20/100、实际每帧只走 10pt，用户改步幅无效，最后不足一步直接吸附），**偶数帧写 size、奇数帧写 position 交替提交（每帧仅一条 AX IPC）**，使拉伸与移动穿插、左右缘对称收缩；PositionChaser 仍走 `advance`。PositionChaser 只写位置、绝不写尺寸。
- **poll 协调**：chaser 活跃期间（`WindowManager.isCentering(window)`）poll 对这扇窗口整轮 return——读到的全是中间帧，照常判定会误触发「用户手动移动」兜底或重复触发居中把动画拽住。chaser 完成回调里 `commit` 目标帧，之后状态机与实际帧一致自然恢复。
- **abort 让位**：chaser 每帧检查 `isPointerHeld`，用户重新按下鼠标立即停（窗口停在当前位置交给手动拖动），不写终帧、不回调。
- `clearState()` 必须调 `WindowManager.stopCentering()`：关闭 #01-1 / 清状态时不能让窗口停在半路继续滑。

## 5.7 #01-3 激活对齐（`ReopenRealignment.swift`，2026-12-05 新增）

- **背景**：照片等 App 会把窗口缩回自己存档的旧帧——既发生在重开时（实测退出帧宽 1710、重开恢复 1686），也发生在运行中的内部时机（日志实录：复位拉宽后 12s 自己缩回并重新居中）。该存档不吸收外部 AX 写入，#01-2 的复位结果会被覆盖。用户拍板方案 3：只在激活瞬间拉一次，不做常驻抢窗口控制权。
- **机制**：`didActivateApplication` → 延迟 0.6s（AX 焦点窗口激活瞬间经常没就绪）→ 焦点窗口宽度**比该 App 该模式的「有效布局帧」窄超过 2pt** 才拉回（写整帧走 #01-2 的 `applyFrame`，含平滑动画与记忆更新）。**只拉大、不拉小（2026-12-07）**：窗口比记忆宽绝不缩小——按 App 记忆的帧可能被对话框尺寸污染（日志实录：迅雷新建任务 596×422 污染 com.xunlei.Thunder，激活 1710×960 主窗口被缩成 596×422），单向拉回后该污染最多导致「该拉大时不拉」，不会再把大窗口缩小；小窗口反向被拉大有面积阈值挡着。**目标选择（2026-12-08 定稿）**：先按当前台前调度状态算模式目标 `modeTarget`（关掉台前调度 → margin=0 → 宽模式顶到头 x=0）；只有当记忆帧「存在、合法（落在某屏可见区内）、且不比 modeTarget 窄」时才沿用记忆帧（治回缩、尊重手动布局），否则一律用 modeTarget。这解决「关掉台前调度后切换窗口仍维持旧窄宽度、不顶头」。
- **手动 vs App 回缩的区分（关键约定）**：指针活动后的 0.5s 采样会话内观察焦点窗口宽度（`ensureWatching()` 单次自续定时器，指针静止 2.5s 且无进行中的变化就停表，空闲零唤醒，不再常驻 0.5s 轮询）；尺寸变化期间 1.5s 内有指针按下/抬起（全局鼠标监听只记时刻，不发权限请求）或采样瞬间指针按住 → 归为用户手动，稳定后把新帧记忆为有效布局帧；无指针参与的回缩（照片 06:12:47 实录）**不更新记忆**，留给下次激活拉回。双击标题栏 / 绿色按钮的缩放在指针活动 1.5s 窗口内，会被正确记忆。
- **门禁（不介入清单）**：**没有记忆帧的 App 也介入**（2026-12-08）——`windowMode(for:)` 默认 .wide，按模式目标顶到头；此前「无记忆帧不碰」会让关掉台前调度后这类 App 切换不顶头；例外 App（skipReset）跳过；面积阈值内小窗跳过（列表优先于面积，同 #01-2）；**系统浮层与空格预览 Quick Look 面板跳过**（2026-12-22，`alignIfNeeded` 与 `sample()` 两处都经 `WindowManager.isSystemOverlay` 判定；预览面板归属 Finder 且尺寸随图片变化，不排除会污染 Finder 布局记忆并触发复位，日志 `activateAlign skip overlay`）；**与屏幕等大的窗口（Finder 桌面视图等）跳过**——AX 不可见小浮窗（Steam 拖动安装器 2026-12-07 实录）前台时 AX 焦点窗口会落到桌面窗口，采样会把桌面误记为用户布局、拉回会把桌面拖走，`adjustCurrentWindow` / `alignIfNeeded` / `sample()` 三处都有等大守卫；竖屏自适应跳过；`chaserState() != nil`（#01-2 动画中）、`isCentering`（#01-1 居中动画中）、指针按住时不插手；自己 App 的窗口跳过。
- **权限**：观察定时器与激活检查都在 `AXIsProcessTrusted()` 门禁内，未授权只空转，绝不弹授权框；授权由 #01-1 / #01-2 的显式动作承担。
- 开关真相是 `Preferences.reopenRealign`（键 `reopenRealign`，默认开）；设置面板在「复位窗口」标签页的「开关」组，Toggle setter 里三件事：写偏好、`ReopenRealignment.shared.setEnabled`、更新 `@AppStorage`。
- **记忆帧 / 拉回目标必须落在某屏可见区内（2026-12-08 新增，不可回退）**：`ReopenRealignment.isFrameWithinScreens()`（3pt 容差，遍历所有屏）在两处设卡——`sample()` 记忆用户布局时、`alignIfNeeded()` 照搬记忆帧当拉回目标时。起因：照片跨屏拖动后 `sample()` 把动画中间残帧 `(322,-89,1710,959)`（底边 y=-89 在屏幕下方）记成有效布局，之后每次激活照搬该帧 → 窗口被「挪歪」。现在离屏帧既不写入记忆、也不当拉回目标（退回居中 `targetFrame`）。
- **已知取舍**（方案 3 的边界）：App 在前台期间自己回缩不追（等下次激活）；纯键盘调整窗口尺寸会被误判为 App 回缩不记忆（下次激活拉回）；**台前调度开关本身不触发重排**（用户 2026-12-08 拍板：只在切换/激活窗口时校正，不做开关监听常驻重排）。

## 5.8 固定尺寸窗口探测（`WindowManager.resizableAxes`，2026-12-07 新增，2026-12-08 改按轴 + ±4pt）

- **`applyFrame` 入口统一探测**： #01-2 复位与 #01-3 拉回共用的唯一写尺寸链路，入口先调 `resizableAxes(window, frame:)`——向 AX 写微调尺寸（**位置 + 尺寸一起写**，2026-12-13 改；位置按探测后尺寸翻转、保持下沿锚定），轮询回读（20ms 间隔，上限 120ms）尺寸变化即「该轴可拉伸」，随后立即写回原帧（位置 + 尺寸都写回）清残留。**横向 / 纵向分别判定**：某轴固定就把该轴的尺寸 + 位置都写回 from（不拉伸也不平移），另一轴照常；两轴都固定才整体跳过。
  - **为什么必须位置 + 尺寸一起写（不可回退）**：旧探测只写 `kAXSize`、位置不动，实测 WorkBuddy 拒绝这种写入（纵向 ±4pt 双向都被夹回）→ 误判纵向固定 → `applyFrame` 把目标高度裁回当前值 → 点复位「左右收了、上下没动」。但它接受「位置 + 尺寸一次写入」（真实 `setFrame` 就是先 pos 后 size），整帧写能一步到位。关键细节：探测位置必须按**探测后尺寸**翻转以保持**下沿**（Cocoa `origin.y`）不动——WorkBuddy 把下沿钉在 Dock 上沿，若沿用原尺寸的 AX 原点会让下沿挪动 4pt 而被拒（实测）。写回原帧时同样要位置 + 尺寸一起写，否则残留 ±4pt 清不掉。
- **步长 ±4pt，不是 ±1pt（重要）**：AX 上报的帧是整数化的，真实宽度 740.5 会报成 741；写 742 / 740 都能「对上」（740 就是真实宽度）→ 固定宽度窗口被判可拉伸 → x 被拽向目标位置，用户看到「打开设置 App 往左飘一下」。4pt 压过 0.5pt 整数化误差上界。**双向互补**：窗口停在自身最大尺寸时 +4 被夹断（-4 能动），最小尺寸反之；两方向都失败才判该轴固定。常规路径 +4 即通过；最坏约 240ms。
- **探测前先 `isFrameSettled()` 挡不稳定帧**（两帧间隔 60ms、四项 ≤0.5pt、且与调用方帧一致）；不稳定时 `applyFrame` 返回 `false`，#01-3 走 `retryCheck` 重试。否则系统开窗动画自己走到 ±4pt 会被当成「接受拉伸」。
- **结论缓存给 #01-1**：探测后写 `Preferences.setHorizontallyFixed(!axes.horizontal, for: bundleID)`，#01-1 读它 → **固定宽度窗口完全不参与自适应居中**（只 commit 状态、不写任何几何）。#01-1 只许写 `AXPosition`、永远不能自己探测，只能共享这里的结论。同一个入口还会写 `Preferences.setAspectLocked(axes.aspectLocked, for: bundleID)`（宽高比锁定，见 5.9）。
- **动机**：固定尺寸窗口（对话框、迅雷新建任务、Steam 安装器、设置 App）AXSize 写不进去，复位却会把它们拽向宽模式目标（屏幕左上角），纯属无意义动作（用户实录）。
- **已知局限**：窗口停在最小宽 × 最大高（或反之）的角点、且 App 拒绝两个方向组合写入时仍会误判；App 处理 AX 写入动画超 120ms 的极端情况也会误判（`restoreHorizontalIfRefused` 兜底还原 x）。
- 探测只在点击复位 / 激活拉回时执行，不在任何轮询里。

## 5.9 内容约束窗口（宽高比锁定）等比放大（2026-12-09 用户要求，不可回退）

- **现象**：有些窗口 AXSize 可写，但写非等比尺寸时 App 会把另一轴联动缩放、强行保住自己的宽高比（实测 QuickTime 主窗口：写 483×955 实得 483×858，比例恒 0.563）。这类窗口既不是「固定尺寸」（两轴都动），也不能按宽模式硬拉到全宽——硬拉只会得到「宽度被夹断 + 高度顶满 + x 被拽到目标位置」，肉眼就是**每次激活都往左歪、不居中**。
- **识别（唯一来源 #01-2 探测）**：`probeAxis` 在探测目标轴的同时回读**另一轴**；目标轴变化了、另一轴也跟着**同向**变化 > 1.5pt ⇒ `ResizableAxes.aspectLocked = true`（1.5pt 阈值压过 AX 整数化误差 0.5pt，普通窗口写宽度时高度纹丝不动）。结论写 `Preferences.setAspectLocked(_:for:)`（与 `horizontallyFixedApps` 同一套「缓存即跨模块契约」模式）。
- **目标（`WindowManager.aspectFit(from:to:)`）**：宽度比例只能从窗口**当前**宽高比等比放大，先碰到哪个天花板就在哪停 —— `宽 = min(目标宽, 可见高 × 宽高比)` 一条 min 的两个分支：
  - **情形 A（偏方 / 偏窄，如 9:16 竖屏视频）**：高先顶满可见区上下沿 → 停，宽度自然短于目标宽（实测 QuickTime 4:5 视频：1920×960 可见区 → 748.5×960，x=585.7 居中）。
  - **情形 B（特别宽，如 21:9）**：高远没顶满 → 宽度到目标宽即停。
  - 位置在目标矩形内居中；幂等（传入已是等比帧时结果就是它自己）。
- **接入**：`targetFrame(..., bundleID:)` 对已判定锁定的 App 在 `baseTargetFrame` 之上过一道 `aspectFit`，因此 #01-1/#01-2/#01-3 拿到的都是**同一份可达目标**（`isAtTarget`、#01-3 的 `frame.width < target.width - 2` 门禁都自动改用等比宽，不再每次激活去追一个不可达的全宽）。`applyFrame` 内对锁定窗口**不做按轴裁剪**（两轴探测都算可拉伸，裁了也不生效），直接写等比帧；本次探测结论当场生效，所以**判定出来的第一次写入就是正确布局**。
- **不要做的事**：不要把这类 App 塞进 `horizontallyFixedApps`（那会让 #01-1 完全不管它，窗口永远停在偏侧）；不要给探测加缓存/节流/优先级之类的保护机制（用户明确反对）。

## 5. 震动实现（踩坑固化，不可回退）

- 强度三档来自 `Preferences.hapticStrength` / `HapticStrength`：轻 = `.alignment` ×1，中 = `.generic` ×2，强 = `.levelChange` ×2（Apple API 无强度参数，用「模式 + 脉冲数」组合；默认轻）。
- **第二脉冲必须在同一同步块内连发**（`for _ in 0..<pulseCount { performer.perform(...) }`）。曾用 `asyncAfter` 延迟 80ms 脱离用户事件上下文，被系统抑制 → 表现为「选中/强没反应」。
- 每次重新取 `NSHapticFeedbackManager.defaultPerformer`（随设备/辅助功能/用户偏好变化）。
- 边界穿越有 0.15s 冷却，防止压在边界上手抖连震成一片。
- **硬件限制**：系统可能整体忽略反馈（手指未接触 Force Touch 触控板、无 Force Touch 硬件），属 Apple 硬性行为，无法从代码绕过。设置面板已就地说明。
- `Performance` 日志：`Diag.log("haptic fire[...]")` 可看强度/模式/脉冲数/App 激活状态。

## 6. 权限、依赖与验证

- 需要辅助功能；签名与路径约定同根 `AGENT.md`。
- **未授权时绝对不能轮询（踩坑固化）**：本模块每轮都读系统级 AX 焦点应用，macOS 15 对「未授权却访问其他 App 窗口」的反应是弹「设备控制和数据访问」对话框。若未授权仍照常起 timer，就会出现「点拒绝 → 下一轮又弹」的无限刷屏。现在的约定：
  - `start()` 先查 `AXIsProcessTrusted()`，未授权只起 1s 的 `permissionTimer`，**只调 `AXIsProcessTrusted()`，不碰任何 AX API**；授权到位后自动升级为正常轮询，无需重启 App。
  - `poll()` 开头二次校验授权，运行中被撤销（TCC 重置 / 系统升级）立刻退回等待态。
  - 系统授权框只在用户显式操作时弹（点开关、点设置里的「去授权」），启动与轮询一律不弹。`requestPermission()` 有 5s 节流。
  - `WindowManager.adjustCurrentWindow()` 同样带 5s 节流，避免连点复位按钮刷屏。
- **TCC 授权跟着 Bundle ID + 签名证书走**：改 `com.example.mactoolbox.*` 这类 Bundle ID 会让旧授权全部失效，用户必须重新勾选一次；`designated requirement` 必须保持 `identifier + certificate leaf` 形式（固定自签名证书），不能退化成 cdhash，否则每次重新构建都要重授权。
- 依赖 Core：`Preferences`、`Notifications`、`WindowManager`（`focusedWindow/getFrame/judgingFrame/setPosition/isIgnoredByArea/targetFrame/applyFrame/chaserState/smoothCenter/isCentering/stopCentering`）、`IgnoredAppsStore/Section`、`SettingsUI`、`Diag`、`StageManagerDetector`。**#01-1 不调用任何写尺寸 API**；写尺寸（`applyFrame` / FrameChaser）只属于 #01-2、#01-3。
- 验证：`./build.sh --modules 02`、`--modules all` 0 error/0 warning；运行后确认：菜单开关即时生效、首次激活居中、用户挪到一侧后激活不再居中、跨屏松手后居中、拉伸不卡顿（尤其双击边缘）、进/出磁吸边界各震一次（需在 Force Touch 触控板上）、浮层（控制中心/Spotlight）不被居中、小窗口透明跳过。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
