# HomePodConnect — #07 解锁连 HomePod

## 1. 定位

- 系统解锁（或唤醒）后，把默认音频输出**无条件**切到选定的 HomePod；**App 触发**：前台切到触发列表里的 App 时也切到目标输出。
- App 触发匹配按 Bundle ID（`Preferences.homepodAppTriggerApps`，JSON 存 bundleID+显示名；改名不受影响），开关 `homepodAppTriggerEnabled`（默认开，列表为空无效果）。触发时立即试一次、失败 2 秒后重试一次；已连上目标则跳过；切走 App 后**不会自动切回**（恢复仍由 #02-4 处理）。目标可选：`Preferences.homepodConnectTargetName`（空 = 任意 HomePod）；「解锁目标」子菜单与设置 Picker 列出**系统当前全部输出源**（CoreAudio 枚举，不筛 HomePod）。记名字不记 ID——AirPlay 设备 ID 每次开机都变。HomePod 经 AirPlay 投音时 CoreAudio 设备名是「AirPlay」而非「HomePod」（本机实测），匹配与切换对两个名字都生效（`homePodNameHints`）。连接失败时日志会列出当前可见的全部输出设备名，便于排查。
- 与 #02-4「HomePod 自动切回」的语义差异：#02-4 是恢复型（曾是默认 → 掉线 → 重现才切回，用户手动切走就放弃）；#07 是解锁场景的强制接管——解锁等于回到电脑，输出就该回 HomePod。两者并存，互不冲突：解锁时 #07 强制切，其余时刻由 #02-4 按恢复语义处理。
- 设备查找与切换**复用 `Modules/Core/AudioMonitor.swift`**：`switchToTargetManually()`（任意 HomePod）、以及为 #07 新增的公开接口 `allOutputDeviceNames()`（枚举输出设备名，去重排序）与 `switchToDevice(named:)`（精确优先、包含次之）。本模块不重复实现 CoreAudio 代码（跨模块共用代码必须放 Core 的约定）。

## 2. 能力与 Spec

| 能力 | 实现 |
| --- | --- |
| `.menu` | 状态（当前输出 / 解锁目标 / App 触发列表）+「解锁目标」子菜单（勾选当前选定项，从当前可见 HomePod 中选）+「立即连上」动作；开关关闭时只显示「已关闭」 |
| `.settings` | 开关 + 当前输出状态 + 手动连接/刷新按钮 + 行为说明 |
| `.lifecycle` | `start` 安装解锁/唤醒通知观察，`stop` 移除并取消挂起重试 |

## 3. 源文件

- `HomePodConnectService.swift` — 解锁/唤醒监听 + 重试切换。`@objc` 回调挂 NSWorkspace（didWake / screensDidWake）与 DistributedNotificationCenter（`com.apple.screenIsUnlocked`，解锁通知必须走分布式中心，与 #02/#03 一致）。
- `HomePodConnectModule.swift` — 模块类 + 设置面板。

## 4. 核心算法：AirPlay 发现重试

解锁后 AirPlay 设备需要几秒才会出现在 CoreAudio 设备列表。`handleUnlock()` 按 `[1.0, 2.5, 5.0]` 秒依次调度重试：

- 每次执行前重读偏好（期间关闭开关则直接放弃）；
- 当前输出已连上选定目标（`HomePodConnectService.matchesTarget(_:)`：空目标包含匹配 HomePod，非空目标精确/包含匹配）→ 跳过，不折腾；
- 命中或耗尽重试即止；挂起任务在下次解锁 / stop 时取消，避免叠加。

## 5. 偏好键（Core/Preferences）

| 键 | 默认 | 说明 |
| --- | --- | --- |
| `homepodConnectOnUnlock` | `true` | 解锁/唤醒后自动连 HomePod |
| `homepodConnectTargetName` | `""` | 目标设备名；空 = 任意 HomePod |
| `homepodAppTriggerEnabled` | `true` | App 触发开关 |
| `homepodAppTriggerApps` | `[]` | 触发 App 列表（JSON：bundleID + name） |

开关变化发 `.toolboxHomePodConnectDidChange`。

## 6. 验证

- 锁屏 → 解锁，`/tmp/mactoolbox_diag.log` grep `解锁连HomePod` 应看到「默认输出已切到 HomePod」；
- 手动把输出切到内建扬声器 → 菜单「解锁目标」子菜单选某个 HomePod → 点「立即连上」→ 输出切到该设备；诊断日志 grep `解锁连HomePod` 应出现设备名；
- 关闭开关后解锁不再切换；
- #02-4 状态机不受影响（强制切换后 `AudioMonitor.check` 自然把 `wasTarget` 置真）。
