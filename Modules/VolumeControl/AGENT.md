# AGENT.md — #04 音量控制模块

本文件是 `Modules/VolumeControl/` 的模块级协作约定。改本模块或音频/DDC 引擎前先读完，并对照 `Modules/Core/AGENT.md` 与 `Modules/BrightnessControl/AGENT.md`。

## 1. 身份与接入

- `manifest.json`：`code = "04"`、`name = "音量控制"`、`symbol = "speaker.wave.2"`、`kind = "feature"`、`moduleClass = "VolumeModule"`。
- 源文件白名单只有 `VolumeModule.swift`（模块类 + 私有设置面板）。**底层逻辑不在本目录**，全部在 `Modules/Core/` 的 DDC/按键/音频引擎。
- **本模块含两个子功能**，菜单与设置面板里用 `#主-子` 标注：`#04-1 音量控制`、`#04-2 HomePod 自动切回`。主编号仍是 `04`，子编号只出现在 UI 文案里，不影响 `code` / 排序 / 偏好键。
- 模块类 `VolumeModule`：
  - `capabilities = [.menu, .settings, .lifecycle]`。
  - `menuSpec`：**两段各自成段并带编号**。第一段 `#04-1  音量控制`：当前输出名、`volumeSummary()`，开启时给「调高一档 / 调低一档」「静音/恢复」、关闭时显示「已关闭」；分隔线后第二段 `#04-2  HomePod 自动切回`：`audioStatusText`（在线/掉线/未接管）、「检查音频输出」「切回 HomePod」。每次打开菜单重建。
  - `settingsSpec`：`AnyView(VolumeSettings())`。
  - `lifecycleSpec`：`start: MediaLevelService.shared.start(brightnessAvailable: false, volumeAvailable: true)`、`stop: .stop()`。
  - 三个 spec 均显式标注可选类型（`: MenuSpec?` 等），否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。

## 2. 设置面板（`VolumeSettings.swift`，在 VolumeModule.swift 内）

- `GroupBox("#04-1  音量控制")` 包住开关与快捷操作：
  - `Toggle("启用音量控制")` 绑定 `Preferences.volumeEnabledKey`（默认 `true`），`onChange` **必须调 `Preferences.setVolumeEnabled(value)`** 发 `.toolboxVolumeDidChange`，让 service 即时重配置。
  - `调高一档 / 调低一档 / 静音 / 恢复`，直接调 `MediaLevelService`，不检查 `volumeOn`（与 #03 一致的差异）。
- `GroupBox("#04-2  HomePod 自动切回")`：
  - 状态文案 `MediaLevelService.shared.audioStatusText`（`.callout`）。
  - `检查输出` → `checkNow()`；`切回 HomePod` → `switchBack()`，失败弹 `NSAlert`（「未找到 HomePod」/「没有名称含『HomePod』的音频输出设备。」）。注意菜单里的「切回 HomePod」走 `switchBackFromMenu`，静默失败不弹窗——两处行为有意不同。
- `PermissionStatusView()`。

## 3. 核心算法（在 `Modules/Core/`）

- **DDC/CI**：`DDCController` 通过 IOAVService I2C 读写外接显示器 VCP `0x62`（音量），与 #03 共用一套控制器（16 档模型、stableKey 持久化、EDID 配对）。内建屏/不支持音量 VCP 的显示器调节无效（部分显示器只实现亮度 VCP）——限制不是 bug。
- **静音/恢复**：`NativeLevel.volume.toggleMute`：当前档 ≠ 0 → 记 `lastNonZero` 并设为 0；为 0 → 恢复到 `lastNonZero ?? 8`。档位持久化键 `NativeLevel.volume.<stableKey>`。
- **音量键双重门槛**：通道启用 + `DisplayAudioGate.isDisplayOutput(display)` 为真（默认输出就是该显示器，HDMI/DP 回传音频）才接管；命中后 KeyMonitor 吞事件。否则放行给系统——**用户切到 HomePod/AirPods 后按音量键调的是系统音量，这是设计行为**。静音键同样过门槛。
- **按键来源**：Apple 键盘 keycode 160/161/158（CGEventTap）；K380 HID usage 0xE9/0xEA/0xE2。`LevelKeyEngine.volume` 负责单击 ±1、连发节奏、按下瞬间锁定目标显示器、到顶停写。音量**瞬时写，不做渐变**（与 #03 亮度不同）。
- **HomePod 仅恢复型状态机**（`AudioMonitor`）：目标名硬编码 `"HomePod"`（精确/包含匹配）。
  - 当前输出是目标 → `wasTarget=true, gone=false`。
  - 非目标且目标不存在 → 若 `wasTarget` 则 `gone=true`。
  - 非目标但目标重现且 `gone=true` → 自动切回目标，清 `gone`。
  - 非目标、目标在线、`wasTarget=true`、`gone=false` → 判定用户主动切走，清 `wasTarget`（**不抢回**）。
  - `wasTarget`/`gone` 持久化到 UserDefaults；唤醒/解锁延迟 2s 检查，输出/设备列表变化 0.4s 检查，`busy` 防重入；`switchToTargetManually()` 立即切回但**不改状态机**。
  - 音频输出变化时 `LevelKeyEngine.volume.keyUp(±1)` 立即停连发，避免切走后继续写显示器 DDC。

## 4. 双通道隔离（与 #03 的关系，最关键）

- `MediaLevelService.start(brightnessAvailable:, volumeAvailable:)` 用 `||` 取并集；`reconfigure()` 算 `brightnessOn/volumeOn = available && Preferences.xxxEnabled`，`enabledChannels` 同时赋给两个 monitor；`AudioMonitor` **只在音量通道启用时启动**。
- 本模块 `start(false, true)`（只登记音量）；#03 `start(true, false)`；都打包则取并集。开关切换由通知即时重配置。
- **只打包 #04**（`--modules 04`）时：亮度键放行给系统，#03 菜单和设置不存在；HomePod 逻辑随 `volumeOn` 生效。
- **不要**把服务简化成单一「媒体总开关」或无条件 start。

## 5. 可观测输出与验证

- 状态文件 `/tmp/mactoolkit_media_status.txt`（每 2s）：字段含 `volumeEnabled / output / steps=volume:x`；菜单 `audioStatusText` 显示 HomePod 状态。
- 验证：`./build.sh --modules 04`、`--modules 03,04`、`--modules all` 0 error/0 warning；外接屏 + 回传音频下：音量键/静音键被接管、切到 HomePod 后音量键归系统、HomePod 掉线再上线自动切回、用户手动切走不抢回；单独打包 04 时亮度键归系统。

## 6. 权限与踩坑

- 需要辅助功能（CGEventTap）；签名固定 `MacToolkit Local Signing`，路径固定 `/Applications/Mac 工具箱.app`，否则 TCC 静默失效。
- `DisplayAudioGate.matches` 用 EDID vendor/model 十六进制 + 名称归一化（两边 ≥4 字符且相等/互含）判断默认输出是否为显示器，是纯函数可自测；匹配失败则音量键放行系统。
- HomePod 名称硬编码 `"HomePod"`，改名或本地化名称不含该字符串则找不到目标。
- 若某键盘同时产生 CGEvent 与 HID 事件可能重复跳档（HID 通道无法吞事件）——已知的硬件边界。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
