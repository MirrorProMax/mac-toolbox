# AGENT.md — #06 推出键锁屏模块

本文件是 `Modules/EjectLock/` 的模块级协作约定。修改本模块或推出键相关逻辑前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "09"`、`name = "推出键锁屏"`、`symbol = "lock.circle"`、`kind = "feature"`、`moduleClass = "EjectLockModule"`。
- 源文件白名单：`EjectKeyLock.swift`（HID 监听 + 长按计时 + 锁屏执行）、`EjectLockModule.swift`（模块类 + 设置面板）。新增文件必须登记到 `manifest.json`。
- 模块类 `EjectLockModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：信息行（名称、长按时长）+ 若开启则「立即锁屏」动作；关闭时只显示「已关闭」。
  - `settingsSpec`：`EjectLockSettings()`。
  - `lifecycleSpec`：`start: EjectKeyLock.shared.start()`、`stop: .stop()`。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- **独立于 #02-1/#02-2**：本模块自带 IOHIDManager，不依赖 `MediaLevelService`、不占 `enabledChannels`；`--modules 09` 单独打包即可工作。

## 2. 设置面板（`EjectLockModule.swift` 内私有 `EjectLockSettings`）

| 分组 | 项目 | 键 / 默认值 | 说明 |
| --- | --- | --- | --- |
| 开关 | 启用推出键锁屏 | `ejectLockEnabledKey` / `true` | `onChange` 必须调 `Preferences.setEjectLockEnabled`，发 `.toolboxEjectLockDidChange` 即时启停监听 |
| 长按设置 | 长按时长 | `ejectLockHoldKey` / `1000`ms | `integerFormatter(200...10000)`；按住不放只锁一次，短按松手不锁 |
| 快捷操作 | 立即锁屏按钮 | — | 直接调 `EjectKeyLock.lockScreen()` |

> 注：2026-12-02 按用户要求删除了设置面板「锁屏方式」分组与菜单「锁屏方式：…」信息行——内部实现细节（login.framework / 回退）对用户无意义，不进 UI。`lockMethod` 仅保留在代码内部，不再展示。

- 偏好键与 setter 定义在 `Modules/Core/Preferences.swift`，通知在 `Core/Notifications.swift`（跨模块共享配置必须放 Core）。

## 3. 核心实现（`EjectKeyLock.swift`）

- **按键识别**：独立 `IOHIDManager`，`IOHIDManagerSetDeviceMatching(mgr, nil)` 匹配所有设备，回调里过滤 `usage page == 0x0C && usage == 0xB8`（Consumer Control / Eject）。与 `Core/HIDKeyMonitor` 同理：推出键不产生 CGEvent，CGEventTap 收不到。
- **长按判定**：
  - `value==1`（按下）且 `armed == false` → 置 `armed=true`、`fired=false`，`DispatchSourceTimer`（主线程）在 `Preferences.ejectLockHoldMs` 后触发。
  - 长按期间重复上报的按下事件被 `armed` 忽略，保证只判定一次。
  - `value==0`（松开）→ `armed=false`、取消定时器；已达时长则只重置状态，不重复锁屏。
- **锁屏执行** `lockScreen()`：
  - 首选 `dlopen(/System/Library/PrivateFrameworks/login.framework/Versions/Current/login)` + `dlsym("SACLockScreenImmediate")`，`@convention(c) () -> Void` 调用；成功返回 `true`。
  - 符号缺失时回退：合成 `⌘⌃Q`（`CGEvent`，keycode 12 = Q，flags `.maskCommand + .maskControl`，`post(tap: .cghidEventTap)`），返回 `false`。**回退需要辅助功能权限且系统未禁用该快捷键**，不可靠。
  - `resolveLockMethod()` 在 `start()` 时探测一次，供菜单/设置展示当前系统可用方式。
- **权限**：IOHIDManager 用 `kIOHIDOptionsTypeNone` 打开，与 Core 的 HID 监听一致；辅助功能不是读写 HID 的硬性前提，但回退路径依赖它。签名/路径约定见根 `AGENT.md`。

## 4. 关键约束与踩坑

1. **推出键偏好必须走 `Preferences.setEjectLockEnabled`**：直接写 `@AppStorage` 不发通知，运行中的监听器不会即时启停。
2. **不要复用 Core 的 `HIDKeyMonitor`**：它绑定 `MediaLevelService` 的 `enabledChannels`（#02-1/#02-2），且 usage 白名单不含 0xB8；单独打包 09 时那条链路不启动。
3. `SACLockScreenImmediate` 是私有 API：动态查找 + 缺失回退，不要改成静态链接；App Store 分发会因私有 API 被拒，本项目是开源自签名本地工具。
4. 短按推出键（未达时长）松手不锁屏；推出键的默认系统行为（如推出磁盘）由系统处理，本模块只做被动监听、不吞事件。
5. 时长改变在下次按下时生效；监听中改时长无需重启 App。
6. 组合编译验证：`--modules 09`（单独）、`--modules all` 均须 0 error。当前系统已验证 `SACLockScreenImmediate` 符号存在。

## 5. 修改指引与验证

- 改时长/开关 → `Preferences` + 设置面板；改长按判定 → `EjectKeyLock.scheduleLock` / `handle`；改锁屏方式 → `lockScreen()` / `resolveLockMethod()`。
- 验证：`./build.sh --modules 09`、`--modules all` 0 error；启动后菜单显示 #06 及「长按 1 秒 锁屏」；设置面板开关/时长可改；实机长按 K380 推出键达 1 秒触发锁屏、短按不锁、按住不放只锁一次。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
