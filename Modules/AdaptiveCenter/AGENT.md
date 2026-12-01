# AGENT.md — #02 自适应居中模块

本文件是 `Modules/AdaptiveCenter/` 的模块级协作约定。修改本模块前先读完，尤其第 2 节交互边界与第 5 节踩坑清单。

## 1. 身份与接入

- `manifest.json`：`code = "02"`、`name = "自适应居中"`、`symbol = "circle.grid.2x2"`、`kind = "feature"`、`moduleClass = "AdaptiveCenterModule"`。
- 源文件白名单：`AdaptiveCenterManager.swift`、`AdaptiveCenterModule.swift`、`AdaptiveCenterSettings.swift`。
- 模块类 `AdaptiveCenterModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。**没有 `.statusItem`**——菜单栏上独立的复位小图标属于 #01，不在本模块内，不要加回来。
  - `menuSpec`：单个开关项，标题为 `"自适应居中：已开启"` / `"自适应居中：已关闭"`，**勾选状态必须走 `item.state = .on/.off`**（与 #01 一致，勾选显示在菜单最左侧）；不要在标题里手打 `✓`，否则勾选位置会和 #01 不一致。点击同时写偏好、调 `AdaptiveCenterManager.setEnabled`、发 `.toolboxAdaptiveCenterDidChange`。
  - `settingsSpec`：`AdaptiveCenterSettings()`。
  - `lifecycleSpec`：`start` 时按 `Preferences.adaptiveCenter` 调 `setEnabled`，`stop` 时 `setEnabled(false)`。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- 开关的唯一真相是 `Preferences.adaptiveCenter`（写走 `Preferences.setAdaptiveCenter`，**该方法不发通知**，由模块菜单/设置自行发 `.toolboxAdaptiveCenterDidChange`）。生命周期启动直接读偏好。

## 2. 交互边界（不要越界）

- 本模块**只做后台监听与居中**，不提供独立菜单栏图标（那是 #01）。
- 设置面板的 Toggle 用自定义 `Binding`，setter 里三件事缺一不可：写 `adaptiveCenter`、`setEnabled(v)`、发通知。
- 设置面板的震动「测试震动」按钮调 `AdaptiveCenterManager.shared.testHaptic()`，文案明确「用『中』档试一下」并说明 Force Touch 限制。

## 3. 设置面板（`AdaptiveCenterSettings.swift`）

| 分组 | 项目 | 键 / 默认值 | 说明 |
| --- | --- | --- | --- |
| 开关 | 自适应居中 Toggle | `adaptiveCenterKey` / `true` | 首次激活/跨屏居中；进/出磁吸各震动一下 |
| 磁吸与反馈（仅开启时显示） | 磁吸范围 | `snapRatioPercentKey` / `8` | 中心磁吸范围占可见区宽/高百分比，1~20 |
| 磁吸与反馈 | 震动强度 | `hapticStrengthKey` / `.light`(0) | 轻/中/强 = 0/1/2，**默认轻** |
| 磁吸与反馈 | 测试震动按钮 | — | 固定中档验证本机触控板 |
| 例外 | 忽略自适应居中的窗口面积 | `ignoreAdaptiveCenterAreaKey` / `240000` | ≤ 此值跳过；0 = 不启用 |
| 例外 | 忽略的 App | `IgnoredAppsSection(feature: .adaptiveCenter)` | 列表优先于面积规则 |

- 数值输入用 Core 的 `integerFormatter` / `NumberRow`。

## 4. 核心算法（`AdaptiveCenterManager.swift`，约 1000 行，改动成本最高）

常驻服务，`setEnabled` 开关；开启时起 60ms 轮询 Timer + 全局鼠标监听 + 应用激活通知；关闭时全部拆除并 `clearState()`。关键常量：`pollInterval=0.06s`、`centerTolerance=2`、`manualMoveTolerance=12`、`verticalCompensationDivisor=6`、`edgeAnimationQuietPeriod=0.35s`、`dragSessionTimeout=5s`、`releaseGrace=0.1s`、`edgeFillStableThreshold=3`、`hapticBoundaryCooldown=0.15s`、`emptyFocusGrace=5`。

十条核心行为（改前务必理解，都是踩坑后固化的）：

1. **首次激活居中**：每窗口一份 `WindowRecord`，`userPositioned=false` 才居中；用户手动挪离中心后不再因激活居中，拖回中心/吸附后恢复；窗口销毁重新打开视为新的首次。记录用 `CFEqual` 匹配 AX 元素（同一窗口每次取到的实例可能不同）。
2. **跨屏**：拖动中一律不写位置，挂起 `pendingCrossScreen`；**等光标松开 + 稳定期后**才用最终帧居中；拖回原屏则尊重用户摆位。
3. **锁定居中式拉伸**：变化前已居中的窗口拉伸时补偿中心；水平每轮补偿，**垂直每 6 轮（≈360ms）一次**，且某端贴边时该轮不写 y（用户体验与系统动画的取舍）。
4. **磁吸震动**：拖动窗口**穿越**磁吸边界（进/出都触发一次），与是否居中/锁定/用户定位无关；拉伸窗口（`updateSnapZone` 里尺寸变了）不触发；模糊系统浮层与过小窗口不触发。
5. **系统浮层完全排除**：控制中心/通知中心/Spotlight/Siri/菜单栏菜单等——三层识别（显式名单 `excludedBundleIDs`/`excludedAppNames` + 系统自带非 Dock 常驻进程 + `AXSystemDialog` 子角色），并在**取窗口之前**判系统级 AX 焦点（`isExcludedFocusedApp`），否则浮层切换瞬间读不到窗口会绕过排除、把原窗口误判为首次激活。
6. **松手判定**：全局鼠标事件（down/dragged/up）为主 + `NSEvent.pressedMouseButtons` 硬件左键状态兜底（`isPointerHeld`），避免系统级拖移丢失 down/up 时提前居中。
7. **贴边补齐**：双击边缘后系统只顶一端，检测到单侧贴边 + 松手 + 帧稳定 3 轮后，主动把另一端拉到对侧边缘；垂直/水平各自独立状态机（每会话只补一次）。
8. **忽略 App 优先于面积**：`trackingRule` 三态 `.skip`（列表勾了居中→透明跳过）/ `.listed`（列表未勾→豁免面积规则）/ `.unlisted`（走面积阈值）。阈值用 `WindowManager.isIgnoredByArea(frame, for: .adaptiveCenter)`，与 #01 的阈值各自独立。
9. **系统边缘动画会话内整轮不写几何**：双击边缘后系统自跑的动画期间（松手 + 尺寸在变，宽/高任一），`edgeAnimationQuietPeriod=0.35s` 把全程串成会话，**整轮 return**，否则磁吸吸附/居中/贴边补齐/水平补偿任一都会把动画拽住（横向尤其明显）。用户按住鼠标拉伸不受门禁影响。
10. **首次激活按记忆模式摆正**：新出现、垂直已铺满的窗口若尺寸与记忆布局不符，先 `straightenToRememberedMode`（拉伸到目标 + 居中），只平移会留下左右缝隙；「忽略列表」中勾了 `.reset` 的 App 完全不参与尺寸摆正。

- 除贴边补齐与首次摆正需要写 `AXSize` 外，其余一律只写 `AXPosition`。AX 无法拦截系统拖动/拉伸，只能事后补偿，有一个轮询间隔内的短暂位移。

## 5. 震动实现（踩坑固化，不可回退）

- 强度三档来自 `Preferences.hapticStrength` / `HapticStrength`：轻 = `.alignment` ×1，中 = `.generic` ×2，强 = `.levelChange` ×2（Apple API 无强度参数，用「模式 + 脉冲数」组合；默认轻）。
- **第二脉冲必须在同一同步块内连发**（`for _ in 0..<pulseCount { performer.perform(...) }`）。曾用 `asyncAfter` 延迟 80ms 脱离用户事件上下文，被系统抑制 → 表现为「选中/强没反应」。
- 每次重新取 `NSHapticFeedbackManager.defaultPerformer`（随设备/辅助功能/用户偏好变化）。
- 边界穿越有 0.15s 冷却，防止压在边界上手抖连震成一片。
- **硬件限制**：系统可能整体忽略反馈（手指未接触 Force Touch 触控板、无 Force Touch 硬件），属 Apple 硬性行为，无法从代码绕过。设置面板已就地说明。
- `Performance` 日志：`Diag.log("haptic fire[...]")` 可看强度/模式/脉冲数/App 激活状态。

## 6. 权限、依赖与验证

- 需要辅助功能；签名与路径约定同根 `AGENT.md`。
- 依赖 Core：`Preferences`、`Notifications`、`WindowManager`（`focusedWindow/getFrame/setPosition/setVerticalFill/setHorizontalFill/targetFrame/applyLayout/isIgnoredByArea`）、`IgnoredAppsStore/Section`、`SettingsUI`、`Diag`、`StageManagerDetector`。
- 验证：`./build.sh --modules 02`、`--modules all` 0 error/0 warning；运行后确认：菜单开关即时生效、首次激活居中、用户挪到一侧后激活不再居中、跨屏松手后居中、拉伸不卡顿（尤其双击边缘）、进/出磁吸边界各震一次（需在 Force Touch 触控板上）、浮层（控制中心/Spotlight）不被居中、小窗口透明跳过。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
