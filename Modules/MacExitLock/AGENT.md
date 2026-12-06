# AGENT.md — #03 退出锁模块

本文件是 `Modules/MacExitLock/` 的模块级协作约定。**本目录混有独立 App 时代的历史残留，改动前必须先读完第 1 节。**

## 1. 编译边界（最重要：哪些文件真正生效）

- `manifest.json`：`code = "06"`、`name = "退出锁"`、`symbol = "lock"`、`kind = "feature"`、`moduleClass = "ExitLockModule"`。
- **真正参与工具箱编译的只有 `manifest.json` 的 `sources` 列出的 8 个文件**（均在 `Sources/MacExitLock/`）：
  `BezelWindow.swift`、`DiagnosticLog.swift`、`EventMonitor.swift`、`HealthMonitor.swift`、`Settings.swift`、`Version.swift`、`ExitLockModule.swift`、`ExitLockService.swift`。
  新增文件必须登记到 `sources`，否则不会被编译。
- **历史残留，不参与工具箱编译，不要当成现状**（保留仅为考古）：
  - `Package.swift`：整个 `Package` 定义被注释；实际编译走仓库根 `build.sh`。
  - `build.sh`：独立 App 的旧脚本，已失效——它引用的 `Sources/MacExitLock/PreferencesWindow.swift` **已不存在**（#03 设置已并入总设置窗口）。产物名/bundle id 也与工具箱不同。
  - `Sources/MacExitLock/main.swift`、`AppDelegate.swift`：旧独立 App 入口与菜单栏逻辑。AppDelegate 里 `updateRunningUI`（图标随状态变化）、权限重试、诊断鼠标监听等**在工具箱版都不生效**：`ExitLockService.start()` 把 `eventMonitor.onRunningStateChanged` 设为空闭包，不刷新任何 UI。
  - `README.md`：描述独立 App 时代（`./build.sh` 部署 `/Applications/Mac退出锁.app`、登录自启等）。其中仍有效的只有会话感知/长按语义、诊断日志说明。登录自启现在归 App 层（`App/LoginItemManager.swift`），**本模块不管**。
  - `.gitignore`：残留 SPM/Xcode 忽略项。
- 结论：**#03 的菜单/设置/生命周期只有 `ExitLockModule` + `ExitLockService` 这一条链路**；不要去改 `AppDelegate`/`main.swift` 期待生效。

## 2. 模块接入（`ExitLockModule.swift`）

- `capabilities = [.menu, .settings, .lifecycle]`（**无 `.statusItem`**，工具箱不为其生成独立图标）。
- `menuSpec`：`ExitLockService.shared.menuItems()` → 信息行 `退出锁 · 保护中/已关闭` + 「打开诊断日志」动作。
- `settingsSpec`：`AnyView(ExitLockSettings())`，通过 `GeneratedModules` → `ModuleRegistry` → `ToolboxSettingsView`（按 `.settings` 过滤）并入总设置窗口左侧的 `#03` 项；宿主在 `capabilityPane` 调 `settings.view()`。**本模块没有自己的 PreferencesWindow**。
- `lifecycleSpec`：`start: ExitLockService.shared.start()`、`stop: .stop()`。
- 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。

## 3. 设置面板（`ExitLockSettings.swift`，在 ExitLockModule.swift 内）

- 用 `@ObservedObject private var state = ExitLockSettingsState()`（命令行 swiftc 无 `@State` 宏插件）。
- Section「开关」：Toggle「退出确认」绑定 `settings.enabled`（默认 `true`），setter 调 `reevaluateTapState()`。
- Section「确认方式」：`Picker` 遍历 `Settings.allowedDurations`（`stride 0.1...1.0 by 0.05`，19 档），`holdDuration` 默认 **0.5s**，读写 clamp `0.1...1.0`。
- Section「例外 App」：逐条展示图标/名称/BundleID + 删除按钮；「加入当前 App」（跳过工具箱自身 Bundle ID）与「加入其他 App…」（NSOpenPanel 选 `.app` 读 Bundle ID）。默认排除 `com.vmware.fusion`（虚拟机键盘虚拟化与主动型 tap 不兼容）。增删改都触发 `reevaluateTapState()`。
- Section「诊断」：`showDiagnosticLog()`（Finder 选中日志文件）。
- 辅助功能权限状态已收口到「应用设置」（PermissionStatusRow），模块面板不再展示；未授权引导走菜单栏图标的「⚠️ 未授权辅助功能 · 点此前往设置」。
- **不要**在这里放登录自启（App 层职责）。

## 4. 核心逻辑

### 服务门面 `ExitLockService.swift`
- `start()`：`installObservers()` → 建 `Settings`/`BezelWindowController`/`EventMonitor` → 设会话状态 → 建 `HealthMonitor` 并注入 `isSessionActive` → `start()` → `onRunningStateChanged = { _ in }`（空） → 请求权限 → `syncTapState()`。
- `stop()`：取消重试 timer、停看门狗、停 monitor、移除观察者。
- `syncTapState()`：`shouldRun = settings.enabled && !excluded(frontmost)`；应跑则 `eventMonitor.start()`，失败则 `startPermissionRetry()`（2s 间隔、最多 30 次≈60s）；否则 `stop()`。**前台命中排除 App 时完全拆除 tap**（而非仅放行），避免干扰虚拟机键盘。
- 5 个观察者：会话失活/激活、唤醒、App 切换、屏幕参数变化。会话失活 → 停 tap；唤醒 → 重建 bezel + `eventMonitor.restart()`；屏幕变化 → bezel 只重定位、不拆 tap。
- 诊断日志：`~/Library/Logs/MacExitLock/diagnostic.log`，上限 1MB 按行截断，串行队列 + 先 `NSLog` 后写文件（`log show` 可查）。

### 事件拦截与长按确认 `EventMonitor.swift`（核心，改动成本最高）
- CGEventTap：`.cghidEventTap` + `.headInsertEventTap` + **`.defaultTap`（主动型，必须能吞事件；`.listenOnly` 会被安全输入模式停用）**；源挂 `CFRunLoopGetMain()`，状态机全在主线程。macOS 15 起 Session 级 tap 受焦点过滤，故必须在 HID 层。
- 只拦**纯 ⌘Q**：排除 Shift/Option/Control（放行 `⌘⇧Q` 等），`qKeyCode = 12`（US QWERTY 物理键码）。其他键按下、Cmd 松开都取消 arming。
- **必须持续长按**由三重闸门保证：`armStartTime`（按下瞬间唯一计时锚点）、`sawQKeyUpSinceArm`（Q 的 keyUp 或 Cmd 松开永久否决本轮）、`confirmQuit()` 里 `guard elapsed >= holdDuration`。快速连点 ⌘Q 结构上不可能触发。
- **Q 的 keyUp 绝不吞**：否则 ABC 输入法收不到 keyUp 会按键失步（单独按 Q 失灵）。auto-repeat 的 keyDown 仍吞掉。
- 进度：`startTimer` 16ms 刷新 `BezelWindow.updateProgress`，`progress >= 1` → `confirmQuit()`。三级守卫 `isArming && armingEpoch == epoch && !sawQKeyUpSinceArm`，`armingEpoch` 作废上一轮残留 timer 回调。
- `confirmQuit()`：先取 `armingApp` 再 `cancelArming()`（否则 App 变 nil，「进度走完但不退出」），最后 `target.terminate()`。工具箱自身不退出。
- **受保护 App（2026-12-07）**：`EventMonitor.protectedBundleIDs`（目前仅 `com.apple.finder`）双重限制——①keyDown 阶段前台命中 → ⌘Q **不吞不拦直接放行**，不启动 arming、不弹进度条（访达对 ⌘Q 本来无动作）；②`confirmQuit` 兜底闸门，命中受保护 ID 拒绝 `terminate`。新增受保护 App 只改这个集合，别走「例外 App」列表（那是用户可编辑的暂停机制，语义不同）。
- 实测结论：被 head-insert tap 吞掉的按键**不会更新 `CGEventSource` 键态表**，所以 `confirmQuit` 里 `qHid/qComb/cmdComb` 只记录不判定。
- `safetyTimer`：`holdDuration + 1.0s` 兜底强制取消。

### 进度浮层 `BezelWindow.swift`
- 240×90 borderless 窗口，`level = .floating`、`ignoresMouseEvents = true`、圆角 16、黑色 alpha 0.72、标题「松手取消退出」+ 进度条。
- **特意不含 `.canJoinAllSpaces` / `.fullScreenAuxiliary`**：跨 Space 的 floating 浮层会干扰 Electron App 的 hit-test（控件点不了）。
- `show()` 用 `CATransaction.setDisableActions(true)` 把进度宽度归零，避免 0.25s 默认动画让进度条先出现在旧位置再缩回。
- 显示器变化只 `adaptToScreenChange()` 重定位不重建；会话切换才 `rebuild()`（丢弃旧 window/layer/view，controller 对象不变，EventMonitor 的 weak 引用仍有效）。

### 看门狗 `HealthMonitor.swift`
- 每 30s（`tolerance = 10%`）检查 tap 是否被系统静默停用；连续 2 次异常 → `monitor.restart()`。`monitor.isRunning == false`（开关关闭或排除暂停）不算异常。
- 覆盖「tap 被停用却不发事件通知」的场景。

## 5. 权限与踩坑

- **只需「辅助功能」，不需要「输入监控」**：`.defaultTap` 主动拦截属辅助功能范畴；输入监控只覆盖 `.listenOnly`。首次启动 `requestPermissionsIfNeeded()` 弹一次授权框；未授权 tap 创建失败后每 2s 轮询最多 30 次，授权后自动恢复。
- 签名必须稳定（固定自签名 `MacToolbox Local Signing`）+ 固定安装路径 `/Applications/Mac 工具箱.app`，否则 TCC 静默失效反复弹框。
- 会话切换/睡眠唤醒会重建 tap + bezel；显示器变化只重定位 bezel。
- 获取日志：设置面板「打开诊断日志」或菜单项 → Finder 选中文件。
- **不要**照抄旧 README/AppDelegate 的描述当成现状（独立图标状态刷新、模块内登录自启都已不存在）。

## 6. 修改指引与验证

- 改开关/时长/排除列表 → `Settings.swift` + `ExitLockModule.swift` 的 `ExitLockSettingsState`，都走 `reevaluateTapState()`。
- 改拦截时序 → `EventMonitor.swift`，务必保住三重闸门、keyUp 不吞、`armingEpoch` 作废、先取 target 再 cancel 四条。
- 改浮层 → `BezelWindow.swift`，不要加回 `canJoinAllSpaces`。
- 验证：`./build.sh --modules 06`、`--modules all` 0 error/0 warning；运行后确认：长按 ⌘Q 进度走满才退出对应 App、快速连点不退出、`⌘⇧Q` 正常、单独按 Q 不失灵、排除 App 前台时不拦截、日志可读、设置里无登录自启项（归 App 层）。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
