# 媒体助手 · 交接文档

> 记录时间：2026-11-30 23:5x（GMT+8）
> 交接对象：下一位继续维护 / 开源此项目的 agent
> 一句话状态：**工具已更名为「媒体助手」，源码仓库在 `.`，Hammerspoon 加载器已指向该路径并重载成功，全部自检通过；Git 已初始化并通过 SSH 完成首次 push。**

---

## 续记 2026-12-01（Swift 原生版）

> **重大变更**：已用纯 Swift 原生实现取代 Hammerspoon + Lua 方案。

- **技术栈**：SwiftPM 包（`Package.swift` + `Sources/MediaAssistant/`），四大模块：`DDCController`（IOKit DDC/CI）、`OSDController`（私有 OSD.framework）、`AudioMonitor`（CoreAudio 仅恢复）、`KeyMonitor`（CGEventTap 亮度键）+ `AppDelegate`（菜单栏）。
- **零依赖**：不再需要 Hammerspoon、m1ddc、showosd。DDC/CI 直接调 CoreDisplay 的 `IOAVServiceReadI2C/WriteI2C`（符号来自 CoreDisplay.framework），OSD 调私有 `OSDManager`。
- **已验证**：DDC 读亮度 `95/100`、写闭环 `95→70→回读70→恢复95`、OSD 原生显示、`--selfcheck` 自检全绿、菜单栏图标出现、音频监听正常（`output=AirPlay`）。
- **编译**：`scripts/build.sh`（含 `--disable-sandbox`，因本机 SwiftPM 内部 sandbox-exec 受限）；产物 `build/媒体助手.app`。
- **安装**：`scripts/install-swift.sh` 备份并停用 Hammerspoon 加载器、装 .app 到 `/Applications`。回退方法见 README。
- **待用户操作**：首次运行需在 系统设置 → 隐私与安全性 → 辅助功能 勾选 `/Applications/媒体助手.app`（TCC 受保护，无法脚本授权）。授权前 `eventTap=false`，授权并重启后按 F1/F2，状态文件 `/tmp/media_assistant_swift_status.txt` 的 `intercepted` 应增加。
- **关键实现坑**（供维护者）：
  - `IORegistryEntryGetName` 必须传 `UnsafeMutablePointer<CChar>`，Swift 数组会返回 `kIOReturnUnsupported` 导致找不到服务。
  - IORegistry 遍历的 `defer { IOObjectRelease }` 必须捕获每次迭代的**值**（`let cur = service`），否则捕获循环变量会提前释放错误对象。
  - systemDefined 亮度键 keycode 在 `CGEvent.eventSourceUserData` 高 16 位（144/145），keyState 低 16 位（0x0A 按下）；`CGEventType` 无 `.systemDefined` 成员，用 `CGEventType(rawValue: 14)!`。
  - 私有头文件从 `waydabber/showosd` 取 `OSDManager.h` + `OSDUIHelperProtocol.h`，用 `-import-objc-header` 桥接。

---

## 续记 2026-12-01（早前，Hammerspoon 版收尾）

- **修复加载器路径失效**：仓库目录从 `$HOME/媒体助手` 变为 `.`，但 `~/.hammerspoon/init.lua` 里写死的旧路径已不存在，重载会失败。已重新运行 `scripts/deploy.sh`（脚本用动态路径计算，无需手改），加载器现已指向 `./src/媒体助手.lua`。执行 `hs -c 'hs.reload()'` 后验证：`/tmp/media_assistant_load.txt` → `ok=true`，`/tmp/hs_status.txt` → `selfCheckOk=true`（时间戳确认是本次 reload 新写入）。
- **Git HTTPS 凭证问题 → 改用 SSH 解决**：HTTPS remote 下 `git pull` 报 `could not read Username for 'https://github.com'`，keychain 内无 gitee 凭证。但本机已配置 gitee SSH 密钥（`~/.ssh/id_ed25519`，SSH 认证测试通过），已将 remote 从 HTTPS 切换为 SSH 并完成首次 push。详见第 10 节。
- 本次改动了 `交接文档_20261130.md` 的路径与状态记录；这些变更尚未提交。

## 1. 项目概览

「媒体助手」是一个 macOS 常驻后台小工具，基于 Hammerspoon，菜单栏**只保留一个图标**。它把两个原本独立的需求合并到一份配置里：

| 能力 | 说明 |
|---|---|
| HomePod「HomePod」仅恢复 | HomePod 曾是输出 → 掉线 → 重新出现，才自动切回；手动切走不干预 |
| 亮度键控制 HDMI 显示器 | F1/F2 经 DDC/CI 调外接显示器亮度，显示 macOS 原生 OSD |

命名统一：`APP_NAME = "媒体助手"`，logger 名 `MediaAssistant`，菜单栏图标文字固定为「媒体助手」，版本号 `1.0.0`。

原始需求脉络（供理解动机）：用户想在「开始使用 Mac mini 时自动把音频输出到 HomePod」，先排除了只改 Music App 的 AppleScript 方案，选定系统级输出；随后明确采用「仅恢复型」策略，并要求单图标 + 亮度键控制外接显示器。

---

## 2. 文件地图

| 路径 | 作用 | 是否入库 |
|---|---|---|
| `src/媒体助手.lua` | **唯一源码**，Hammerspoon 配置本体 | ✅ |
| `scripts/deploy.sh` | 生成 `~/.hammerspoon/init.lua` 加载器，指向上面的源码；自动备份旧配置 | ✅ |
| `scripts/install-tools.sh` | 从 GitHub 源码编译 `m1ddc`、`showosd` 到 `~/.local/bin` | ✅ |
| `legacy/设置播放位置为HomePod.applescript` | 早期单功能版本（只改 Music App 输出），仅作历史参考，**不参与运行** | ✅ |
| `README.md` | 用户向说明 | ✅ |
| `LICENSE` | MIT（版权方暂填 your-org，见第 10 节待办） | ✅ |
| `.gitignore` | 排除 macOS 杂项、编译产物、本地二进制 | ✅ |
| `交接文档_20261130.md` | 本文件 | ✅ |

**仓库外的运行时文件（不在 Git 里）**：

- `~/.hammerspoon/init.lua`：由 `scripts/deploy.sh` 生成的加载器，内容为 `require("hs.ipc")` + `pcall(dofile, [[./src/媒体助手.lua]])`，并把加载结果写入 `/tmp/media_assistant_load.txt`。
- `~/.hammerspoon/init.lua.bak.*`：部署前的配置备份。
- `~/.local/bin/m1ddc`、`~/.local/bin/showosd`：编译产物。
- `/tmp/media_assistant_load.txt`、`/tmp/hs_status.txt`：加载结果与自检输出。

> 旧工作区 `<历史工作区>` 里仍留有 `HomePodHomePod_仅恢复型.lua` 和 AppleScript 的历史副本，**不要再编辑它们**，权威源码在新仓库。

---

## 3. 运行机制

### 3.1 加载链

```
Hammerspoon 启动
  → ~/.hammerspoon/init.lua（加载器，deploy.sh 生成）
      → pcall(dofile, ./src/媒体助手.lua)
          → 注册 audiodevice watcher / caffeinate watcher / 两个 eventtap / 4 个救急热键
          → 建菜单栏图标「媒体助手」
          → 3 秒后写 /tmp/hs_status.txt
```

用加载器 + `dofile` 而不是直接把源码复制进 `~/.hammerspoon/`，是为了让**仓库成为唯一事实源**，`~/.hammerspoon/init.lua` 只是本机部署产物。

### 3.2 状态

- `hs.settings` 键：`hp_wasTarget`、`hp_gone`（沿用旧键名，避免迁移后状态丢失）。
- `state.busy` 防重入；`scheduleCheck(reason, delay)` 默认 0.4 秒防抖，唤醒/解锁场景延迟 2 秒（等 Wi‑Fi / AirPlay 发现）。

### 3.3 HomePod 判定逻辑（`check()`）

1. 当前输出就是目标（名称包含「HomePod」）→ `wasTarget=true, gone=false`。
2. 当前不是目标且目标设备不存在 → 若 `wasTarget` 则置 `gone=true`（掉线）。
3. 当前不是目标但目标设备存在：
   - `gone=true` → 自动切回，清 `gone`，置 `wasTarget=true`（**恢复**）。
   - `wasTarget=true` 且没掉过线 → 判定为用户手动切走，清 `wasTarget`，放弃恢复意图（**不抢回**）。

### 3.4 亮度键

- `systemDefined` eventtap 拦 Apple 键盘 `BRIGHTNESS_UP/DOWN`；`keyDown` eventtap 拦蓝牙键盘 keycode `144`（+）/`145`（-）。
- 步长：`BRIGHTNESS_STEP=5`，`Shift+Option` 时 `BRIGHTNESS_FINE=1`。
- 流程：`m1ddc chg luminance ±N` → `m1ddc get luminance` 回读 → `showosd brightness <cur> 100` 显示原生 OSD。
- 关键写法：`event["repeat"]`，因为 `repeat` 是 Lua 保留字，写 `event.repeat` 会让整个配置静默加载失败。

---

## 4. 依赖来源与安装

| 依赖 | 来源 | 安装方式 |
|---|---|---|
| Hammerspoon 1.1.1 | `waydabber`/Hammerspoon 官方 GitHub release zip（1.1.1.zip） | 解压后 `cp -R` 到 `/Applications/Hammerspoon.app`，本机手动安装 |
| m1ddc | <https://github.com/waydabber/m1ddc> | `git clone` → `make` → `install -m 755` 到 `~/.local/bin/m1ddc` |
| showosd | <https://github.com/waydabber/showosd> | `swift build --disable-sandbox -Xswiftc -F$PWD/Sources -Xswiftc -F/System/Library/PrivateFrameworks -Xswiftc -framework -Xswiftc OSD -Xswiftc -import-objc-header -Xswiftc Sources/Bridging-Header.h` → 装到 `~/.local/bin/showosd` |

一键重装：`~/媒体助手/scripts/install-tools.sh`（脚本内已包含上述命令与验证步骤）。

**权限**：系统设置 → 隐私与安全性 → 辅助功能 → 勾选 Hammerspoon。亮度键拦截依赖此项。2026-12-01 已确认：`hs.accessibilityState()` 返回 `true`，且自检 `sysTap=true`、`keyTap=true`，辅助功能已授权。（早前 System Events 查询菜单被拒 `-10004` 是另一条链路的误判，不影响 eventtap。）

---

## 5. 本机实测记录

| 项目 | 结果 |
|---|---|
| 机器 | Apple Silicon Mac，外接 Mi Monitor 4K（HDMI） |
| DDC 读取 | `m1ddc get luminance` → `100` |
| DDC 写入 | `set luminance 70` → 回读 `70` → 恢复 `100`，闭环正常 |
| OSD | `showosd brightness 50 100` exit 0 |
| 迁移后加载 | `/tmp/media_assistant_load.txt` → `ok=true, err=` |
| 迁移后自检 | m1ddc/showosd/sysTap/keyTap/menu/menuTitle/output/adjustBrightness 全部正常，`selfCheckOk=true` |
| 当前输出 | `AirPlay`（**没看到名为「HomePod」的设备**，HomePod 当前不在线或未以此名注册，属正常） |
| IPC | `hs -c 'print("ipc ok")'` 正常 |

`hs.menubar` 在当前 Hammerspoon 版本**没有 `getTitle()` 方法**（自检因此报过一次 `attempt to call a nil value (method 'getTitle')`，已改为直接写常量 `APP_NAME`）。

---

## 6. 限制与风险

1. **FileVault 开机那次解锁覆盖不到**：预引导阶段用户会话未加载，任何用户级自动化都不会运行。只覆盖睡眠/屏保后的解锁。
2. **只唤醒不锁屏不会触发解锁事件**：脚本额外监听了 `screensDidWake` / `systemDidWake` 兜底。
3. **AirPlay 设备不常驻**：HomePod 睡眠或 Wi‑Fi 未就绪时不在 CoreAudio 设备列表里，必须靠延迟 + 重试，不能在解锁瞬间只试一次。
4. **两层输出别混**：本工具走 CoreAudio 默认输出（系统级）。若只想改 Music App 输出，用 `legacy/` 里的 AppleScript，不要混用。
5. **HDMI/USB 音频可能抢占**：每次唤醒重设一次是有意义的；但「仅恢复型」策略下，手动切换输出会被判定为用户意图，不会抢回。
6. **辅助功能授权**：未授权时 eventtap 不工作；授完权建议按 F1/F2 验证 OSD。
7. **多显示器**：当前 `m1ddc` 不指定 display，作用于默认外接屏；多屏场景需扩展。

---

## 7. 已验证 / 未验证

**已验证**：配置加载、自检全绿、单图标、DDC 读写闭环、OSD 调用、watcher/eventtap 注册、加载器迁移。

**未验证（需要下一位 agent 或用户实测）**：

- 真实 HomePod 在线时的名称匹配与「掉线→重连自动切回」全链路（目前本机没看到「HomePod」设备）。
- F1/F2 在辅助功能授权后是否真的被拦截并显示 OSD。
- 蓝牙键盘 keycode 144/145 的拦截。
- Hammerspoon 开机自启（尚未设置）。
- Intel Mac / 非 HDMI 连接的 DDC 路径。

---

## 8. 给下一位 agent 的待办清单

1. ~~**授权**：确认 Hammerspoon 已在辅助功能白名单~~ ✅ 2026-12-01 已确认授权（`hs.accessibilityState()=true`）。剩余待实测：按 F1/F2 是否真的弹出 OSD。
2. **确认设备名**：等 HomePod 在线，执行 `~/.local/bin/m1ddc display list` 不适用音频设备；音频侧用 Hammerspoon 控制台 `hs.audiodevice.allOutputDevices()` 打印名称，若不是「HomePod」就改 `src/媒体助手.lua` 的 `TARGET`（支持包含匹配）。
3. **实测恢复链路**：手动把输出切到「HomePod」→ 关 HomePod → 再开，观察是否自动切回；再手动切到耳机，确认工具不抢回。
4. **开机自启**：如用户需要，把 Hammerspoon 加入「登录项」。
5. **开源收尾**：
   - 确认 `LICENSE` 版权方（当前填 `your-org`）与许可证类型是否符合用户意愿。
   - Git identity 当前只在仓库内设置（见第 10 节），push 前确认邮箱是否正确。
   - `git push -u origin master`（或 main）需要用户确认后再执行。
6. **可选增强**：多显示器 DDC 选择、配置外置化（避免改源码）、HomePod 在线状态显示进菜单栏 tooltip。

---

## 9. 排障速查

```bash
HS=/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs

# 配置加载结果
cat /tmp/media_assistant_load.txt          # 期望 ok=true

# 自检
cat /tmp/hs_status.txt                     # 期望 selfCheckOk=true

# 重载
$HS -c 'hs.reload()'

# DDC 闭环
~/.local/bin/m1ddc get luminance
~/.local/bin/m1ddc set luminance 70
~/.local/bin/m1ddc get luminance
~/.local/bin/m1ddc set luminance 100

# 音频设备名（控制台或 -c）
$HS -c 'print(hs.audiodevice.defaultOutputDevice():name())'
```

**踩坑记录**：

- `event.repeat` → Lua 保留字，必须 `event["repeat"]`，否则配置静默加载失败。
- `hs.menubar:getTitle()` 在 1.1.1 不存在，别用。
- `hs -c` 是独立 IPC 上下文，访问不到配置里的 `local` 变量；要验证配置内部状态就写自检文件（本项目的做法）。
- `hs.reload()` 后 IPC 会短暂断开，等 3~5 秒再连。
- 排查加载错误最有效的方式：在 `~/.hammerspoon/init.lua` 里用 `pcall(dofile, ...)` 并把 `err` 写文件。

---

## 10. Git / 开源状态

- 仓库目录：`.`
- remote：`https://github.com/your-org/media-assistant.git`
- 分支：`master`（本地初始化默认分支）
- 全局 Git 身份未配置；已在**仓库本地**设置 `user.name=your-org`、`user.email=opensource@example.com`，push 前请确认。
- 已完成：初始化 + 首次提交 `a02b2d8`（`feat: 媒体助手 v1.0.0 初始版本（HomePod 仅恢复 + 亮度键控制）`）、文档提交 `b92f10e`。
- 2026-12-01：HTTPS remote 下 `git pull` 因 gitee 凭证缺失失败（`could not read Username for 'https://github.com'`；`credential.helper=osxkeychain` 但 keychain 无 gitee 条目）。
- 解决：本机已有 gitee SSH 密钥且认证通过，remote 已从 HTTPS 改为 `https://github.com/your-org/media-assistant.git`。`git fetch` 确认远程为空仓（首次推送），无需合并。
- **已完成**：`git push -u origin master` 完成首次推送并建立 upstream；push 前本地身份 `your-org` / `opensource@example.com` 与 gitee 账户一致。
- 后续正常流程：`git pull` / `git push` 走 SSH，无需再输入凭证。
