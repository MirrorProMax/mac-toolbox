# AGENT.md — #09 Steam增强

## 1. 身份与能力

- 编号 `#09`，名称「Steam增强」，符号 `gamecontroller`，目录 `Modules/SteamEnhancer/`。
- 能力 `[.menu, .settings, .lifecycle]`；`moduleClass = SteamModule`。
- 源文件：
  - `SteamPreferences.swift`：偏好键与默认值（模块自管，不污染 Core）。
  - `SteamAutoMinimize.swift`：#09-1 失焦自动最小化引擎。
  - `SteamModule.swift`：模块类、菜单项、设置面板、生命周期。

## 2. #09-1 失焦自动最小化

- **场景**：开启台前调度时，Steam 主界面失焦不会像其它窗口那样自动缩到左边（占着当前桌面）。开启 #09-1 后，Steam 主界面一旦失焦即自动最小化，等效于缩到左边。
- **开关**：`steamAutoMinimizeEnabled`（Bool，默认 `false`），菜单「失焦自动最小化」与设置页「启用」共用；`SteamAutoMinimize` 在 `init` 注册 `UserDefaults.didChangeNotification`，因此设置页 / 菜单 / 外部 `defaults write` 改动都能即时启停。
- **目标窗口识别（关键）**：Steam 主界面窗口**不属于** `com.valvesoftware.Steam` 主进程，而属于 accessory 进程 `com.valvesoftware.steam.helper`（bundle ID `com.valvesoftware.steam.helper`，标题 `Steam`，子角色 `AXStandardWindow`，面积最大的可见窗口，阈值 400000 pt² 排除小弹窗）。同时扫描 `com.valvesoftware.steam` 与 `com.valvesoftware.steam.helper`。
- **失焦判定**：每 0.4s 一次，取 `WindowManager.focusedWindow()` 与 Steam 主窗口比对 pid + 帧（±4pt）；不一致并持续 0.6s 才判定失焦，两次最小化之间冷却 2s。最小化后主窗口从 AX / CG 列表消失，直到用户重新唤回并取得焦点才进入下一轮。
- **最小化路径（实测结论）**：
  1. 先试公开 AX 写入 `kAXMinimizedAttribute = true`（对标准 Cocoa 窗口零闪烁）。
  2. Steam 的 CEF 窗口**不响应** AX：`AXMinimized` 写入静默无效（读回仍 0）、`AXMinimize` 动作报 -25205、窗口无 `AXMinimizeButton` 子元素、`NSRunningApplication.hide()` 对 accessory 进程返回 false、`CGEventPostToPid` 定向 ⌘M 在非前台时被忽略。
  3. 兜底：临时 `steamApp.activate(options: [])` → 延迟 0.18s 向 HID tap 投递 ⌘M（触发 Steam 自己的 `performMiniaturize:`）→ 延迟 0.18s 恢复原前台 App。`minimizing` 标志防止流程中重入。
- **权限红线**：`AXIsProcessTrusted() == false` 时 `tick()` 直接返回，完全不碰 `AXUIElement*`；授权框只由「应用设置」里的「去授权」按钮触发，本模块绝不主动弹。
- **验证方式**：开启开关后把焦点切到 Finder 等其它窗口，约 1.5s 内 Steam 主窗口应从 CGWindowList 与 AX 列表消失（Steam 进程仍在、`steam_osx` 与 `Steam Helper` 均存活）；`NSRunningApplication.activate`  Steam Helper 可唤回主窗口，确认是最小化而非关闭。
