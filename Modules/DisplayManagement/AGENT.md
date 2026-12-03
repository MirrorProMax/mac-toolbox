# AGENT.md — #02 显示器管理模块

本文件是 `Modules/DisplayManagement/` 的模块级协作约定。合并原「亮度控制」(#02-1)、「家庭灯亮度跟随」(#02-2)、「音量控制」(#02-3)、「HomePod 自动切回」(#02-4)、「显示器接入」(#02-5)。改本模块或共用的 DDC/按键/音频引擎前先读完，并对照 `Modules/Core/AGENT.md`。

## 1. 身份与接入

- `manifest.json`：`code = "02"`、`name = "显示器管理"`、`symbol = "display"`、`kind = "feature"`、`moduleClass = "DisplayManagementModule"`。
- 源文件白名单：`HomeLightFollow.swift`、`HADisplayBridge.swift`、`BrightnessSettings.swift`、`VolumeSettings.swift`、`HADisplaySettings.swift`、`DisplayManagementModule.swift`。**DDC/按键/档位/音频/MQTT 引擎都在 `Modules/Core/`**。
- 子功能编号：#02-1 亮度控制、#02-2 家庭灯亮度跟随、#02-3 音量控制、#02-4 HomePod 自动切回、#02-5 显示器接入。子编号只在源码 / 文档里区分，UI 不显示（菜单 / 设置只显示 `#02`），不影响 `code` / 排序 / 偏好键。
- 模块类 `DisplayManagementModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：五段各自成段并带子编号，每次打开菜单重建。#02-1 显示目标显示器与 `brightnessSummary()`，开时给调亮/调暗；#02-2 显示跟随状态；#02-3 显示当前输出与 `volumeSummary()`，开时给调高/调低/静音；#02-4 显示 `audioStatusText` 与检查/切回动作；#02-5 显示桥状态，总开关开时给唤醒/息屏动作。
  - `settingsSpec`：`DisplayManagementSettings()`，用 `TabView` 承载三套原面板：亮度（内分 #02-1/#02-2）、音量（#02-3/#02-4）、接入（#02-5）。命令行 swiftc 无 `@State` 宏，不引入自定义选择状态。
  - `lifecycleSpec`：`start` 一次调用 `MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: true)`（服务内部按开关取交集），再启动 `HomeLightFollowService` 与 `HADisplayBridge`；`stop` 反序停三者。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
- 合并后不再有「单独打包 #02-1 或 #02-3」的能力：`--modules 02` 即整套显示器管理，未启用的通道由偏好开关放行给系统。

## 2. 设置面板要点（不要回退）

- #02-1 `Toggle("启用亮度控制")` 的 `onChange` **必须调 `Preferences.setBrightnessEnabled(value)`**——单改 `@AppStorage` 不发 `.toolboxBrightnessDidChange`，运行中的 service 不会重配置。
- #02-2 开关必须走 `Preferences.setHomeLightFollowEnabled` 发 `.toolboxHomeLightFollowDidChange`；快捷指令选择器 `SearchableShortcutPicker` 按 `localizedStandardCompare` 自然排序、中英文不区分大小写子串搜索，状态放 `HomeLightFollowService` 单例。关灯→最亮开关走 `setHomeLightZeroToMax`。轮询默认关闭，打开后才显示间隔（默认 10000ms）。
- #02-3 开关必须调 `Preferences.setVolumeEnabled(value)` 发通知；设置里的「切回 HomePod」失败弹 `NSAlert`，菜单里的 `switchBackFromMenu` 静默失败——两处行为有意不同。
- #02-5 任一配置变化统一走 `Preferences.notifyHAConfigChanged()`。端口填 **1883**（8123 是 HA 网页端口，设置页已有橙色警告）。

## 3. 核心算法（在 `Modules/Core/`，本模块只负责开关与 UI）

- **DDC/CI**：`DDCController` 通过 IOAVService I2C 读写外接显示器 VCP `0x10`（亮度）/ `0x62`（音量）。排除内建屏，按 EDID vendor+serial 配对，`stableKey = "%04X-%08X"`。内建屏 / 不支持对应 VCP 的显示器调不动，是限制不是 bug。
- **16 档模型**：`NativeLevel.brightness/volume`，0 = 全灭/静音，默认 8；档位按 stableKey 持久化。亮度平滑是「目标 + 实际」每 20ms 推 1 DDC 单位、追上即停，无时长/步长设置项；音量瞬时写，**不要接进平滑路径**。
- **按键隔离**：`MediaLevelService` 以 `brightnessAvailable/volumeAvailable ||` 取并集，`reconfigure()` 再与各自偏好开关取交集生成 `Set<LevelChannel>` 赋给 `KeyMonitor` / `HIDKeyMonitor`；未启用的通道放行给系统。Apple 键盘走 CGEventTap，K380 等走 HID。#02-3 还要过 `DisplayAudioGate.isDisplayOutput`（默认输出是显示器回传音频才接管），切到 HomePod/AirPods 后音量键归系统。**唤醒/解锁后事件监听与 DDC 句柄都会失效**，由 `MediaLevelService.observeSessionResume()` 延迟 2s 统一重建；不要只靠 tap 回调里的 `tapDisabledByTimeout` 重启用（睡眠后回调不会再来）。
- **HomePod 仅恢复型状态机**（`AudioMonitor`）：目标名硬编码 `HomePod`；掉线后重现且 `wasTarget=true, gone=true` 才自动切回；用户主动切走不抢回。状态持久化，唤醒/解锁延迟 2s 检查。
- **家庭灯跟随**（`HomeLightFollow.swift`）：普通 AppKit App 不能直连 HomeKit（受限 entitlement），用系统「快捷指令」的「获取家庭状态」动作读灯的 0~100 亮度，只从灯读、不回写。默认**事件驱动**（解锁 / 唤醒 / 开关变更 / 立即应用），不周期轮询，避免菜单栏反复出现快捷指令提示。解锁通知必须走 `DistributedNotificationCenter.default()`。`shortcuts run` 带 15 秒超时，锁屏时失败只更新状态不改亮度。
- **睡眠/唤醒**（`DisplayWake.swift`）：`wakeDisplay()` 合成 mouseMoved 等价 `caffeinate -u`；`sleepDisplay()` 走 IODisplayWrangler，兜底 `pmset displaysleepnow`。**DDC 0xD6 不作电源通道**（息屏后 DDC 停止应答）。桥运行时可挂 IOPM 断言阻止 Mac 睡眠，让息屏期间命令仍可送达。
- **MQTT 桥**（`HADisplayBridge.swift` + `Core/MQTTClient.swift`）：自研 MQTT 3.1.1、QoS0、自动重连指数退避封顶 60s、keepalive，零第三方依赖。主题前缀 `mactoolbox/display/*`，Discovery 与状态 `retain=true`，availability `mactoolbox/display/availability`。只注册一个 `light` 实体（亮度）：亮度 0=息屏、0→1~100=唤醒一次后写 DDC 0x10、非零之间只调光。音量已改为 HA 侧 `template media_player`（`device_class: tv`，只报 VOLUME_STEP）在家庭 App 出 +/- 步进按钮，工具箱不再注册音量 light 滑条（连接时发空 retain config 清理旧实体），但仍订阅音量命令主题、发布 `mactoolkit/display/volume/brightness_state` 供 HA 回写 input_number。HA 侧配置见根目录交接文档 `交接文档_HA侧音量步进对接.md`（不入库）。唤醒后延迟 0.6s 写 DDC，新命令取消旧写入，MQTT 回调统一切主线程。旧独立电源 switch 已删除，连接时发空 retain config 清理 HA 残留。**订阅必须包含 `brightness_command_topic`（`mactoolbox/display/brightness/brightness_command`）与音量对应主题**：Discovery 把它和 `command_topic` 注册成两个不同主题，家庭 App 拖滑条发的是前者；只订阅 `command_topic` 会漏掉具体亮度，只剩 turn_on(ON) 被按 `lastBrightness` 写成固定值。`handle` 的两个 case 也要同时匹配两组主题。`/tmp/mactoolbox_diag.log` 里 grep `MQTT 收到` / `写 DDC` 可看原始 payload、max 与实际写入值。
- **本机调光回传（键盘 → 家庭 App）**：订阅 Core 的 `.toolboxNativeLevelDidChange`（#02-5 单例常驻 observer，`stop()` 不移除）。只接受 `stableKey == targetDisplay()` 的通知——另一台外接屏调光不污染这个实体。全部处理切主线程（与 `isAsleep` 的线程约定一致），按通道各自 **200ms 防抖**，末次值为准；`publishBrightnessState` / `publishVolumeState` 再按百分比去重，值没变就不发 MQTT。空闲时零开销；按住键连发时 chaser 不收敛、Core 只发一条通知；瞬时路径（音量 / 关平滑）每键一条通知，被 200ms 防抖合并，上限约 5 次/秒。**桥自己下发命令走 `DDCController.writeVCPOnly`、不经过 NativeLevel，天然不会回环**；家庭灯跟随走 NativeLevel，同步到 HA 是期望行为。`stop()` 取消所有防抖任务并清去重缓存；重连时清缓存强制上报一次，避免家庭 App 停留旧值。亮度 0 只表示息屏，不覆盖唤醒记忆值 `lastBrightness`。

## 4. 可观测输出与验证

- `/tmp/mactoolbox_media_status.txt`（每 2s）、`/tmp/mactoolbox_homelight_status.txt`、`/tmp/media_assistant_hid_events.log`、`/tmp/mactoolbox_diag.log`（grep `MQTT` / `息屏`）。
- 验证：`./build.sh --modules all` 0 error / 0 warning；外接屏上按键亮度渐变与音量跳档、关开关后按键放行系统、HomePod 掉线自动切回、快捷指令读取灯亮度、HA broker 连上后出现 1 个 light 实体（亮度）且 0 息屏 / 非零唤醒调光，另出现步进 media_player 实体；**键盘改亮度后家庭 App 滑条在约 0.2~0.5 秒内跟上，按住连发时滑条不抖动**。单独打包 `01` / `02` 也要能编译。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
