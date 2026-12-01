# 媒体助手（Media Assistant）

macOS 常驻后台小工具：**纯 Swift 原生实现**，菜单栏只保留一个图标，把「HomePod 播放位置恢复」和「亮度键控制外接显示器」整合在一起。无 Hammerspoon、无外部工具依赖。

所属仓库：[Mac 工具箱](../../README.md) · 模块路径 `Modules/MediaAssistant`

## 功能

1. **HomePod「HomePod」仅恢复型**
   - 只有当名为「HomePod」的 HomePod 曾是默认输出、之后掉线、又重新出现时，才自动切回。
   - 手动切到耳机 / 显示器 / 其他设备时，工具不干预，也不会偷偷抢回来。
   - CoreAudio 监听默认输出与设备列表变化；唤醒 / 解锁后延迟 2 秒检查。
   - 状态用 `UserDefaults` 持久化（沿用旧键 `hp_wasTarget` / `hp_gone`）。

2. **亮度和音量键控制外接显示器（跟随光标）**
   - **目标显示器 = 光标所在的那台**。通过 `IOAVServiceCopyEDID` 读取每台 DCPAVServiceProxy 的 EDID，用 vendor+serial 与 CoreGraphics 显示器 ID 精确配对，多屏时互不串扰；光标不在可 DDC 控制的显示器上时，音量键放行给系统。
   - 双通道捕获按键：
     - **CGEventTap**：Apple 键盘亮度键（keycode 144/145）、音量键（160/161）、静音（158）。
     - **IOHIDManager**：罗技 K380 等外接键盘（HID Consumer Control 页 0x0C，亮度 `0x6F/0x70`、音量 `0xE9/0xEA`、静音 `0xE2`）。这类键**不产生 CGEvent**，必须直接读 IOHID——这是 K380 此前"完全没反应"的根因。
   - 控制项：**亮度 VCP 0x10**、**音量 VCP 0x62**、静音（音量降到 0，再按恢复）。
   - **音量闸门：只有默认音频输出就是目标显示器时才接管音量键**。通过 CoreAudio 读默认输出设备的 UID/名称，用 EDID vendor+model（本机 UID `XXXXXXXX...` 对应 vendor `0x61A9`、model `0x27A1`）与显示器精确配对，名称作兜底。输出是 HomePod / AirPods / 内置扬声器时，音量键与静音键**完全放行给系统**去调真实输出设备，菜单栏音量操作也同步禁用。`--gate-test` 可验证判定。
   - **16 档原生手感**：亮度/音量都按 0...16 档（0 档=全灭/静音，同 macOS 音量 16 格 OSD）；单击 ±1 档，按住约 0.45s 后连发并从 140ms 加速到 50ms，松开立即停止，到顶/到底自动停写 I2C。档位按显示器 EDID 标识分别持久化，启动时按实际 DDC 值校准。
   - DDC 值对齐到每档区间中点；全程纯硬件 DDC/CI，不做软件调光/软件音量。按用户偏好关闭 OSD 浮层（macOS 27 上系统 OSD 进度条恒 0），音量/亮度靠实际效果与盲按反馈。
   - 零外部依赖：DDC 走私有 `IOAVServiceReadI2C/WriteI2C/CopyEDID`。

3. **单菜单栏图标**
   - `LSUIElement` 后台 App，无 Dock 图标，只留一个「辅助」风格星芒图标。
   - 下拉菜单可查看目标显示器、切回HomePod、调亮度/音量/静音、退出。

## 目录结构

```
.
├── Package.swift                       # SwiftPM 清单
├── Sources/MediaAssistant/
│   ├── main.swift                      # 入口 + --selfcheck / --gate-test / --set-lum / --set-vol 自检参数
│   ├── AppDelegate.swift               # 菜单栏 + 生命周期 + 排障状态文件
│   ├── DDCController.swift             # 多显示器 EDID 映射 + 通用 VCP 读写（亮度/音量）
│   ├── DisplayResolver.swift           # 光标所在显示器解析
│   ├── OSDController.swift             # OSD 开关（按偏好关闭）
│   ├── AudioMonitor.swift              # CoreAudio 音频输出监听 + 仅恢复状态机
│   ├── DisplayAudioGate.swift          # 音量闸门：默认输出是否属于目标显示器（EDID UID 匹配）
│   ├── KeyMonitor.swift                # CGEventTap 媒体键拦截（Apple 键盘）
│   ├── HIDKeyMonitor.swift             # IOHIDManager 亮度/音量键（罗技 K380 等）
│   ├── NativeLevel.swift               # 16 档逻辑亮度/音量 + 每档中点映射 DDC
│   ├── LevelKeyEngine.swift            # 统一按键手感（单击/连发加速/松开）
│   ├── DebugLog.swift                  # /tmp 按键事件日志（排障用，超 256KB 自动截断）
├── scripts/
│   ├── build.sh                        # 编译 + 打包 .app
│   ├── install-swift.sh                # 安装并停用 Hammerspoon 加载器
│   ├── deploy.sh                       # [旧版] Hammerspoon 加载器部署（回退用）
│   └── install-tools.sh                # [旧版] 编译 m1ddc/showosd（回退用）
├── src/媒体助手.lua                    # [旧版] Hammerspoon Lua 源码（历史备份）
├── legacy/                             # 早期 AppleScript 版本
├── 交接文档_20261130.md                # 维护者交接文档
└── LICENSE                             # MIT
```

## 环境要求

- macOS 13+，Apple Silicon（DDC/CI 走 `DCPAVServiceProxy`，已在 Apple Silicon Mac + HDMI 验证）
- Swift 5.9+（本机 Swift 6.3 + CommandLineTools 可用，无需完整 Xcode）

## 编译与安装

```bash
# 1. 编译并打包 .app
./scripts/build.sh

# 2. 安装到 /Applications 并停用 Hammerspoon 加载器（会备份）
./scripts/install-swift.sh

# 3. 授权辅助功能（首次必须，亮度键拦截依赖）：
#    系统设置 → 隐私与安全性 → 辅助功能 → 勾选 /Applications/媒体助手.app
#    可直接打开：open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

# 4. 启动
open -a /Applications/媒体助手.app
```

## 自检 / 排障

```bash
EXE="/Applications/媒体助手.app/Contents/MacOS/MediaAssistant"

# 只读自检（枚举 DDC 显示器、读亮度/音量 + 音频输出闸门 + 辅助功能状态）
"$EXE" --selfcheck

# 验证音量闸门（当前输出 / 假扬声器 / 其他显示器 三种判定）
"$EXE" --gate-test

# 写亮度/音量验证（设为 70 / 40 并回读）
"$EXE" --set-lum 70
"$EXE" --set-vol 40

# 模拟一次 16 档按键
"$EXE" --step 1
"$EXE" --vol-step -1

# 运行状态（App 运行时每 2 秒刷新）
cat /tmp/media_assistant_swift_status.txt
# 期望：accessibility=true, eventTap=true, cursorDisplay/targetDisplay 正确，
#       brightness=level=N/16 ddc=x/100, volume=level=M/16 ddc=y/100
#       output=当前音频输出, volumeGate=true 表示音量键接管显示器
# 输出切到扬声器/HomePod 后 volumeGate=false，音量键交给系统；
# 按键后 intercepted / hidKeys / steps 计数应增加（音量闸门关闭时 volume steps 不变）
# 详细按键时间戳：cat /tmp/media_assistant_hid_events.log
```

常见状态：

- `accessibility=false` / `eventTap=false`：App 未加入辅助功能白名单，见安装步骤 3。命令行 `--selfcheck` 里的 `accessibility` 反映的是命令行进程身份，可能与 .app 不同，以状态文件为准。
- `brightness=error:...`：DDC 服务未找到，确认外接屏通过 USB-C/DP Alt Mode 或支持的 HDMI 连接。
- 亮度键没反应：确认辅助功能已勾选后**重启 App**；再按 F1/F2 看状态文件 `intercepted` 是否增加。

## 回退到 Hammerspoon 版

```bash
# 恢复加载器
cp ~/.hammerspoon/init.lua.swift-switch.* ~/.hammerspoon/init.lua
/Applications/Hammerspoon.app/Contents/Frameworks/hs/hs -c 'hs.reload()'

# 退出 Swift 版
pkill -f "/Applications/媒体助手.app/Contents/MacOS/MediaAssistant"
```

旧版依赖 `m1ddc` / `showosd` 仍在 `~/.local/bin`，可继续使用。

## 技术说明

- **DDC/CI**：复刻 `waydabber/m1ddc` 的 IOKit 路径——遍历 `Location=External` 的 `DCPAVServiceProxy`，经 `IOAVServiceWriteI2C` 发 VCP 请求、`IOAVServiceReadI2C` 读回并校验校验和；乱回复自动重试一次。亮度 VCP=0x10、音量 VCP=0x62；MCDP29xx 桥接芯片走 0xB7 地址。
- **多屏映射**：私有 `IOAVServiceCopyEDID` 读每台显示器 EDID，用 vendor+serial 匹配 CoreGraphics 显示器；按键时以 `CGEvent(source: nil).location` 判断光标所在屏。
- **OSD**：按用户偏好关闭。macOS 27 上私有 OSD API 已失效（showosd 官方工具也弹不出），系统 OSD 因显示器音频设备无音量属性而进度条恒 0；按用户偏好不显示浮层，纯靠实际音量变化与盲按反馈。DDC 控制本身不受影响。
- **SwiftPM 构建**：私有 framework 参数通过 `build.sh` 的 `-Xswiftc` 注入；因本机 SwiftPM 内部 `sandbox-exec` 受限，`--disable-sandbox` 是必需的。

更完整的实现细节与接手须知见 [`交接文档_20261130.md`](交接文档_20261130.md)。

## 许可

MIT，见 [LICENSE](LICENSE)。
