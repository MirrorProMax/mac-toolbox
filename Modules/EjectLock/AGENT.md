# AGENT.md — #06 推出键自定义模块

本文件是 `Modules/EjectLock/` 的模块级协作约定。修改本模块或推出键相关逻辑前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "06"`、`name = "推出键自定义"`、`symbol = "lock.circle"`、`kind = "feature"`、`moduleClass = "EjectLockModule"`。
- 源文件白名单：`EjectKeyLock.swift`（HID 监听 + 短按/长按判定 + 两种动作执行）、`EjectLockModule.swift`（模块类 + 设置面板）。新增文件必须登记到 `manifest.json`。
- 模块类 `EjectLockModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：信息行（名称 + 当前动作）+ 按当前动作给「立即锁屏」或「立即打开应用」；关闭时只显示「已关闭」。
  - `settingsSpec`：`EjectLockSettings()`。
  - `lifecycleSpec`：`start: EjectKeyLock.shared.start()`、`stop: .stop()`。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- **独立于 #02-1/#02-2**：本模块自带 IOHIDManager，不依赖 `MediaLevelService`、不占 `enabledChannels`；`--modules 06` 单独打包即可工作。

## 2. 设置面板（`EjectLockModule.swift` 内私有 `EjectLockSettings`）

| 分组 | 项目 | 键 / 默认值 | 说明 |
| --- | --- | --- | --- |
| 开关 | 启用推出键自定义 | `ejectLockEnabledKey` / `true` | `onChange` 必须调 `Preferences.setEjectLockEnabled`，发 `.toolboxEjectLockDidChange` 即时启停监听 |
| 推出键动作 | 长按锁定 / 单击打开应用 | `ejectActionModeKey` / `0`（长按锁屏） | 0 = `ejectActionLock`，1 = `ejectActionLaunchApp`；默认沿用旧行为，老用户升级后不会被突然改成打开应用 |
| 推出键动作 | 应用路径 | `ejectLaunchAppPathKey` / `/System/Applications/Siri.app` | 「选择应用…」用 NSOpenPanel，`allowedContentTypes = [.application]`；路径失效时运行时回退到 Siri |
| 推出键动作 | 时长阈值 | `ejectLockHoldKey` / `500`ms | `integerFormatter(200...10000)`；两种模式共用，长按模式是锁屏触发时长，单击模式是「短按」上限 |
| 快捷操作 | 立即锁屏 / 立即打开应用 | — | 按当前动作调 `EjectKeyLock.lockScreen()` 或 `launchApp()` |

> 注：2026-12-02 删除了「锁屏方式」分组与菜单行——内部实现细节（login.framework / 回退）对用户无意义。`lockMethod` 只留在代码内部。

- 偏好键与 setter 定义在 `Modules/Core/Preferences.swift`，通知在 `Core/Notifications.swift`（跨模块共享配置必须放 Core）。
- **旧落盘键一律不改**：`ejectLockEnabled` / `ejectLockHoldMs` 保留原字符串；新增 `ejectActionMode` / `ejectLaunchAppPath`。改字符串等于静默丢用户设置。

## 3. 核心实现（`EjectKeyLock.swift`）

- **按键识别**：独立 `IOHIDManager`，`IOHIDManagerSetDeviceMatching(mgr, nil)` 匹配所有设备，回调里过滤 `usage page == 0x0C && usage == 0xB8`（Consumer Control / Eject）。与 `Core/HIDKeyMonitor` 同理：推出键不产生 CGEvent，CGEventTap 收不到。
- **短按 / 长按判定**（两种动作互斥）：
  - `value==1`（按下）且 `armed == false` → 置 `armed=true`、`fired=false`，主线程 `DispatchSourceTimer` 在 `Preferences.ejectLockHoldMs` 后触发。
  - 长按期间重复上报的按下被 `armed` 忽略，只判定一次。
  - 定时器到点只置 `fired=true`：锁屏模式调 `lockScreen()`；单击模式什么都不做，靠 `fired` 让松手时不误触发应用。
  - `value==0`（松开）→ `guard armed` 挡掉重复松开；取消定时器，`fired == false` 且当前是单击模式才调 `launchApp()`。
- **2 秒兜底只在锁屏模式做**：锁屏会话切换可能吞掉松手事件，`armed` 卡住会让功能永久失效。单击模式不锁屏、松手不会丢，若也兜底会在用户按住不放时中途复位，重复上报的按下可能被误判成单击。
- **锁屏执行** `lockScreen()`：
  - 首选 `dlopen(/System/Library/PrivateFrameworks/login.framework/Versions/Current/login)` + `dlsym("SACLockScreenImmediate")`，`@convention(c) () -> Void` 调用；成功返回 `true`。
  - 符号缺失时回退：合成 `⌘⌃Q`（CGEvent，keycode 12 = Q，flags `.maskCommand + .maskControl`，`post(tap: .cghidEventTap)`），返回 `false`。**回退需要辅助功能权限且系统未禁用该快捷键**，不可靠。
  - `resolveLockMethod()` 在 `start()` 时探测一次，供菜单/设置展示当前系统可用方式。
- **打开应用** `launchApp()`：`FileManager.fileExists` 命中就用配置路径，否则 `NSWorkspace.urlForApplication(withBundleIdentifier: "com.apple.Siri")` 回退；`NSWorkspace.openApplication` 异步打开，失败写日志。不吞事件，系统原有的推出行为照常发生。

## 4. 关键约束与踩坑

1. **推出键偏好必须走 `Preferences.setEjectLockEnabled`**：直接写 `@AppStorage` 不发通知，运行中的监听器不会即时启停。
2. **不要复用 Core 的 `HIDKeyMonitor`**：它绑定 `MediaLevelService` 的 `enabledChannels`（#02-1/#02-2），且 usage 白名单不含 0xB8；单独打包 06 时那条链路不启动。
3. `SACLockScreenImmediate` 是私有 API：动态查找 + 缺失回退，不要改成静态链接；App Store 分发会因私有 API 被拒，本项目是开源自签名本地工具。
4. 短按在锁屏模式下什么都不做、在单击模式下打开应用；按住到阈值后松手两种模式都不触发新动作。推出键的默认系统行为（如推出磁盘）由系统处理，本模块只被动监听、不吞事件。
5. 时长与动作模式改变在下次按下时生效（回调每次读 `Preferences`），无需重启 App，也不需要新通知。
6. 组合编译验证：`--modules 06`（单独）、`--modules all` 均须 0 error。当前系统已验证 `SACLockScreenImmediate` 符号存在。

## 5. 修改指引与验证

- 改时长/开关/动作/应用路径 → `Preferences` + 设置面板；改短按长按分流 → `EjectKeyLock.handle` / `scheduleDeadline`；改锁屏方式 → `lockScreen()`。
- 验证：`./build.sh --modules 06`、`--modules all` 0 error；启动后菜单显示 #06 及当前动作；设置面板切换两种模式后菜单文案跟着变；实机长按 K380 推出键达阈值锁屏、单击松手打开 Siri（或所选应用）、按住到阈值后松手不触发应用、按住不放不重复触发。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
