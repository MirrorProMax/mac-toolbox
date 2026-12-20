# AGENT.md — #02 显示器管理模块

本文件是 `Modules/DisplayManagement/` 的模块级协作约定。合并原「亮度控制」(#02-1)、「音量控制」(#02-2)、「接入 Home Assistant」(#02-3)；原「家庭灯亮度跟随」已移除。2026-12-07 编号紧凑重排（页签连续化，HA/Sidecar 前移为 3/4）；同日 HomePod 自动切回整体移除（连同 Core 的 `AudioMonitor`）。改本模块或共用的 DDC/按键/音频引擎前先读完，并对照 `Modules/Core/AGENT.md`。

## 1. 身份与接入

- `manifest.json`：`code = "02"`、`name = "显示器管理"`、`symbol = "display"`、`kind = "feature"`、`moduleClass = "DisplayManagementModule"`。
- 源文件白名单：`HADisplayBridge.swift`、`BrightnessSettings.swift`、`VolumeSettings.swift`、`HADisplaySettings.swift`、`DisplayManagementModule.swift`。**DDC/按键/档位/音频/MQTT 引擎都在 `Modules/Core/`**。
- 子功能编号：#02-1 亮度控制、#02-2 音量控制、#02-3 接入 Home Assistant、#02-4 解锁自动 Sidecar。2026-12-07 用户决定：页签编号必须连续，子编号与页签一一对应。子编号在**设置页标签前缀**里显示：`1. 亮度` / `2. 音量` / `3. 接入 Home Assistant` / `4. Sidecar`，编号与名称用点号分隔；菜单与其它 UI 仍只显示 `#02`，不影响 `code` / 排序 / 偏好键。
- 模块类 `DisplayManagementModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：四段各自成段，每次打开菜单重建。#02-1 显示目标显示器与 `brightnessSummary()`，开时给调亮/调暗；#02-2 显示当前输出与 `volumeSummary()`，开时给调高/调低/静音；#02-3「接入 Home Assistant」显示桥状态，总开关开时给唤醒/息屏动作。
  - `settingsSpec`：`DisplayManagementSettings()`，用 `TabView` 承载四套面板：亮度（#02-1）、音量（#02-2）、接入 Home Assistant（#02-3）、Sidecar（#02-4）。命令行 swiftc 无 `@State` 宏，不引入自定义选择状态。
  - `lifecycleSpec`：`start` 一次调用 `MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: true)`（服务内部按开关取交集），再启动 `HADisplayBridge`；`stop` 反序停两者。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- 合并后不再有「单独打包 #02-1 或 #02-2」的能力：`--modules 02` 即整套显示器管理，未启用的通道由偏好开关放行给系统。

## 2. 设置面板要点（不要回退）

- #02-1 `Toggle("启用亮度控制")` 的 `onChange` **必须调 `Preferences.setBrightnessEnabled(value)`**——单改 `@AppStorage` 不发 `.toolboxBrightnessDidChange`，运行中的 service 不会重配置。
- #02-1「显示亮度 OSD」开关（2026-12-13，默认开）：`onChange` 调 `Preferences.setBrightnessOSDEnabled(value)`。`Core/BrightnessOSD.swift` 在亮度**目标值设定时**（`NativeLevel.writeValue`，非落定时——亮度平滑追赶连发时落定会滞后）于目标屏顶部正中弹灵动岛风格胶囊（太阳 + 16 段亮度格 + 目标百分比，滑入/淡出），每次显示现读偏好，关掉即不弹。工具箱吞掉亮度键后 macOS 原生亮度提示不出现，别指望系统提示。
- #02-2 开关必须调 `Preferences.setVolumeEnabled(value)` 发通知。（HomePod 切回 UI 已随功能移除。）
- #02-2「显示音量 OSD」开关必须调 `Preferences.setVolumeOSDEnabled(value)`（默认开）：`Core/VolumeOSD.swift` 在音量落定时于目标屏幕顶部正中弹一个「灵动岛」风格深色胶囊浮层（喇叭 + 16 段音量格 + 真实 DDC 百分比，顶部滑入/淡出），每次显示现读该偏好，关掉即不弹。工具箱吞掉音量键后 macOS 原生 OSD 不会出现，别指望系统提示。
- **两个 OSD 互斥（2026-12-13 用户要求）**：`Core/OSDCoordinator.swift` 保证同一时间屏幕上只有一个胶囊。音量和亮度的 `show` 在 main 队列开头各自 `claim`，后来者**同步**收起另一方（`dismiss()` 不排队，避免两个 show 连续入队后互相收起导致两个都不显示）；自然淡出后 `release`。不要为了「两个都看得到」把互斥去掉——同时调音量+亮度会互相遮挡。
- #02-3 任一配置变化统一走 `Preferences.notifyHAConfigChanged()`。端口填 **1883**（8123 是 HA 网页端口，设置页已有橙色警告）。
- **亮度滑条 0% = 息屏 / 唤醒 = 最低亮度（2026-12-20 定稿：背光归零，弃用电源码）**：`HADisplayBridge.setChannel(.brightness, 0)` 走 `enterSleep()`——对每台跟随屏 `NativeLevel.brightness.setPercent(0)` **把 DDC 亮度写 0（背光全灭）**，家庭上报 0，装唤醒监听。**两条路都不要走**：① Mac 侧 `DisplayWake.sleepDisplay()`（IODisplayWrangler）/ `pmset displaysleepnow` 本机实测报成功却不黑屏——UURemote（向日葵）持续持有 `PreventUserIdleSystemSleep` + 注入 `UserIsActive` 挡住 display sleep；② DDC 电源码 `0xD6=0x02`（standby）实测让控制板断电重启、唤醒后视频链路未重建 → **花屏，需物理关开显示器才恢复**（UU 远程正常证明 Mac 帧缓冲没问题，花屏在显示器链路侧）。亮度写 0 只灭背光、控制板与视频链路全程存活，无花屏。唤醒检测走 `startWakeMonitor()`（CGEventTap listenOnly 监听 mouseMoved/keyDown/scrollWheel）；检测到活动即 `wakeFromSleep()`：直接写回最低亮度（家庭 1% 对应值）、家庭同步 1%，**无需电源码、无需 3s 延迟、无需 invalidate 重建句柄**。家庭 App 主动把 0 拖到非零、键盘亮度键、菜单「立即唤醒」统一走 `wakeFromSleep()`。**不要改回 `CGDisplayIsAsleep` 轮询**（本机实测恒 0，会把真实息屏状态冲掉）。**别再把 0xD6 电源码加回来**：花屏是硬件链路问题，软件改参数救不了。

## 3. 核心算法（在 `Modules/Core/`，本模块只负责开关与 UI）

- **DDC/CI**：`DDCController` 通过 IOAVService I2C 读写外接显示器 VCP `0x10`（亮度）/ `0x62`（音量）。**管辖边界（2026-12-09 用户明确）**：`#02` 只管理「非 Apple 的显示器」——`DisplayDevice.isManagedByToolbox`（内建 `CGDisplayIsBuiltin == 0` + EDID 厂商号 ≠ `0x0610`）是唯一判定，`externalDisplays()` / `ddcDisplay(for:)` / `deviceLocked(for:)` 全部按它过滤。内建屏、iPad Sidecar、Apple 外接屏（Studio Display）由 macOS 原生接管：光标在其上时 `DisplayResolver.target()` 返回 nil，按键放行给系统（系统自己调、自己出 OSD），写入侧也被挡。按 EDID vendor+serial 配对，`stableKey = "%04X-%08X"`。不支持对应 VCP 的显示器调不动，是限制不是 bug。
- **百分比步进模型（2026-12-08 亮度从 16 档改为百分比）**：`NativeLevel.brightness/volume` 每按一次键在 DDC 值域上加减 `max(1, round(max × stepPercent / 100))`，clamp 到 `0...max`（0 = 亮度全灭 / 音量静音）。步幅：**亮度 `Preferences.brightnessStepPercent` 默认 5%**（设置页「1 亮度」的「每次调整幅度」，1~50）、音量 `Preferences.volumeStepPercent` **默认 4%**（2026-12-09 用户要求 1%→2%→5%→4%）。16 档 `levelCount` 只剩状态展示与静音恢复用途。**步进以目标值为基准累加，不得改用实际值**（亮度平滑追赶滞后，用实际值会把连发退化成匀速滑动）。亮度平滑是「目标 + 实际」匀速追赶、追上即停：**每 tick 走 1% 满量程**（`max/100` 个 DDC 单位，至少 1），间隔 `Preferences.chaseStepIntervalMs`（默认 30ms，设置页「步进间隔」可调 1~1000 实测；速率按百分比归一，不同满量程走完时间一致）；音量瞬时写，**不要接进平滑路径**。
- **按键隔离**：`MediaLevelService` 以 `brightnessAvailable/volumeAvailable ||` 取并集，`reconfigure()` 再与各自偏好开关取交集生成 `Set<LevelChannel>` 赋给 `KeyMonitor` / `HIDKeyMonitor`；未启用的通道放行给系统。Apple 键盘走 CGEventTap，K380 等走 HID。#02-2 还要过 `DisplayAudioGate.isDisplayOutput`（默认输出是显示器回传音频才接管），切到 HomePod/AirPods 后音量键归系统。**唤醒/解锁后事件监听与 DDC 句柄都会失效**，由 `MediaLevelService.observeSessionResume()` 延迟 2s 统一重建；不要只靠 tap 回调里的 `tapDisabledByTimeout` 重启用（睡眠后回调不会再来）。
- **睡眠/唤醒**（`DisplayWake.swift`）：`wakeDisplay()` 合成 mouseMoved 等价 `caffeinate -u`；`sleepDisplay()` 走 IODisplayWrangler，兜底 `pmset displaysleepnow`——**这两条 Mac 侧路径本机实测无效（UURemote 挡 display sleep），只作保留，不再用于 #02-3 息屏**。曾短试用 DDC 0xD6 电源码（`powerOff`/`powerOn`）做硬关屏，实测唤醒花屏已删除，勿再加回。#02-3 亮度 0% 的实际息屏 = **DDC 亮度写 0（背光归零）**，走 `NativeLevel` 统一链路（详见本节末条）。桥运行时可挂 IOPM 断言阻止 Mac 睡眠，让息屏期间命令仍可送达。
- **MQTT 桥**（`HADisplayBridge.swift` + `Core/MQTTClient.swift`）：自研 MQTT 3.1.1、QoS0、自动重连指数退避封顶 60s、keepalive，零第三方依赖。主题前缀 `mactoolbox/display/*`，Discovery 与状态 `retain=true`，availability `mactoolbox/display/availability`。注册两个 `light` 实体（亮度、音量）：**亮度联动归 #02 管辖的显示器且平滑变化**（**桥只写目标值**：逐台跟随联动的屏按各自映射算 DDC 百分比，交 `NativeLevel.brightness.setPercent` 统一追赶；桥**不再自建追赶器、不直接写 DDC**——键盘与家庭 App 都在目标值层互动，实际值的 DDC/软件写入只有 NativeLevel 一条链路。2026-12-08 按用户架构主张重构，删除原 `BrightnessChaser` 类 + `adoptExternalWrite` + `.toolboxNativeLevelWillChange` 用户接管补丁。**HA 滑条绑定目标亮度**：目标值在 writeChannelDDC 立即上报，追赶由 NativeLevel 静默完成——HA 滑条不爬行。家庭 0~100 → 每台 `最低亮度~最高亮度`（上下限按 stableKey 存 `haBrightnessMinLevels`/`haBrightnessMaxLevels`，默认 0/100、设默认值不落盘；**下限可为负（-100~100）**：映射模型（2026-12-07 用户定稿）——最低/最高即「家庭 0 / 100 对应的显示器亮度」，一条线性等比 `lo + p·(hi-lo)/100` 夹紧 0~hi，最低为负时底部直接落 0（无任何特判分支）；反算同一条线性反解 `(dd-lo)·100/(hi-lo)`。例：lo=-10、hi=100 时家庭 0 → 0、家庭 5 → 0、家庭 10 → 1、家庭 100 → 100）；0=Mac 侧息屏（2026-12-19 改，见本节末条与 Core AGENT），物理唤醒后落最低亮度并上报家庭 1%（曾有的独立 `switch.显示器激活` 实体已移除，`mactoolbox/display/sleep/*` 主题不再使用，连接时发空 retain 清理 HA 残留）；**联动对象只有归 #02 管辖的屏**（外接 + 非 Apple + 有 DDC）——内建屏 / iPad Sidecar / Apple 外接屏不纳入，2026-12-09 用户明确「#02 的目的是管理非 Apple 的显示器」，同期删除 `SoftwareBrightness` 软件调光后端与 `V-`/`B-` 虚拟屏构造（`V-`/`B-` 只剩 `DisplayDevice.isLegacyUnmanagedKey` 用来把历史遗留的映射行从设置界面滤掉）；音量（2026-12-07 改绑）= 目标显示器的 **DDC 音量**（VCP 0x62，`NativeLevel.volume.setPercent`，与 #02-2 键盘同一链路、同一台目标屏：`DisplayResolver.target()` + `DisplayAudioGate.isDisplayOutput` 门禁）；本机键盘改音量经 `.toolboxNativeLevelDidChange`（音量分支）300ms 防抖回传家庭滑条，DDC 百分比即滑条百分比。旧口径「Mac 系统输出音量」已弃用并删除 `Core/SystemVolumeController.swift`——HDMI/DP 显示器音频多数不可控（Mi Monitor 实测读写均失败，实体永远停在 HA 初始值）且与「显示器音量」语义不符；两个实体同属一个 HA 设备（`identifiers: mactoolbox_<显示器key>`），但 HA HomeKit Bridge 按实体生成配件，家庭 App 里显示为两个设备。设置面板监听 `didChangeScreenParametersNotification` 实时刷新显示器列表。唤醒后延迟 0.6s 写 DDC，新命令取消旧写入，MQTT 回调统一切主线程。旧独立电源 switch 已删除，连接时发空 retain config 清理 HA 残留。**订阅必须包含 `brightness_command_topic`（`mactoolbox/display/brightness/brightness_command`）与音量对应主题**：Discovery 把它和 `command_topic` 注册成两个不同主题，家庭 App 拖滑条发的是前者；只订阅 `command_topic` 会漏掉具体亮度，只剩 turn_on(ON) 被按 `lastBrightness` 写成固定值。`handle` 的两个 case 也要同时匹配两组主题。`/tmp/mactoolbox_diag.log` 里 grep `MQTT 收到` / `写 DDC` 可看原始 payload、max 与实际写入值。
- **本机调光回传（键盘 → 家庭 App，仅亮度）**：只订阅 Core 的 `.toolboxNativeLevelDidChange`（#02-3 单例常驻 observer，`stop()` 不移除）。只接受 `stableKey == 参考屏（第一台 DDC 屏）` 的通知——其它屏调光不污染家庭滑条；上报前按该屏映射下限反算（haPercent(fromDDCPercent:)）。全部处理切主线程（与 `isAsleep` 的线程约定一致），按通道各自 **200ms 防抖**，末次值为准；`publishBrightnessState` / `publishVolumeState` 再按百分比去重，值没变就不发 MQTT。空闲时零开销；按住键连发时 chaser 不收敛、Core 只发一条通知；瞬时路径（音量 / 关平滑）每键一条通知，被 200ms 防抖合并，上限约 5 次/秒。**回环防护靠去重、不靠抑制（2026-12-08）**：桥也走 NativeLevel 后，HA 命令会经「目标值→落定→上报 HA」回传一次，但 `publishBrightnessState` 的百分比去重（`lastPublishedBrightness`）+ 每条命令先乐观上报目标值，使落定回传与之相等而不再发——幂等，不会抖动、不刷屏，故不需要专门的抑制机制。目标值层是纯 last-write-wins：键盘与家庭 App 后写覆盖先写，迟到的 HA 写入覆盖键盘也接受（用户明确要求，不做键盘保护）。`stop()` 取消所有防抖任务并清去重缓存；重连时清缓存强制上报一次，避免家庭 App 停留旧值。亮度 0 只表示息屏，不覆盖唤醒记忆值 `lastBrightness`。

## 4. 可观测输出与验证

- `/tmp/mactoolbox_media_status.txt`（每 2s）、`/tmp/media_assistant_hid_events.log`、`/tmp/mactoolbox_diag.log`（grep `MQTT` / `息屏`）。
- 验证：`./build.sh --modules all` 0 error / 0 warning；外接屏上按键亮度渐变与音量跳档、关开关后按键放行系统、HA broker 连上后出现 2 个 light 实体（亮度、音量）且 0 息屏 / 非零唤醒调光；**键盘改亮度后家庭 App 滑条在约 0.2~0.5 秒内跟上，按住连发时滑条不抖动**。单独打包 `01` / `02` 也要能编译。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。

## #02-4 解锁自动 Sidecar（SidecarAutoConnect.swift，2026-12-04）

- **触发**：①App 启动（登录项拉起 = 开机登录完成，覆盖无头 Mac 重启拿回屏幕的场景；重试 2/6/12/20/30s，开机后设备发现更慢）②解锁（`com.apple.screenIsUnlocked`）/ 唤醒（didWake / screensDidWake），重试 1.5/4/8s + **在线显示器里没有任何非内建屏**（Mac mini 无内建屏 0 台也触发；开关 `sidecarAutoConnectEnabled`，默认开）。
- **实现**：Sidecar 无公开 API，走 `SidecarCore` 私有框架 + ObjC runtime 精确签名调用（`method_getImplementation` + unsafeBitCast；**禁止 perform 调 BOOL/void 方法**——perform 假定返回对象，非对象返回直接段错误）。入口：`SidecarDisplayManager.sharedManager` → `devices`（附近可用目标）→ 过滤 `offersAdditionalDisplay` → `connectToDevice:completion:` 实连。
- **实测（2026-12-04）**：枚举到 iPad14,9，连接回调无错误，system_profiler 出现 iPad 原生分辨率 2270x1578 —— 链路成立。**坑**：`-[SidecarDevice status]` 是非对象返回，NSLog %@ 即崩，不要调；`@convention(block)` 闭包过 `AnyObject` 参数要 unsafeBitCast。
- **本机调光回传联动**：iPad 以 Sidecar（V- 前缀）重连后自动进 #02-1 亮度映射列表（名字缓存 `haDisplayNames`，断开后设置列表仍显示、标「不在线」）。
- **验证**：断开 Sidecar（控制中心）→ 锁屏解锁 → 2s 内 iPad 自动重连；Diag 日志 grep `SidecarAutoConnect`。
