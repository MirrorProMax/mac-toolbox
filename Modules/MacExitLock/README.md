# Mac退出锁

> macOS 菜单栏小工具。拦截 `⌘Q` 快捷键,**要求长按一段时间才真正退出前台 App**,防止误触把工作中的程序关掉。参考 [CommandQ](https://commandqapp.com/) 的核心机制重新实现。

## 定位

- **做什么**:驻留菜单栏,接管全局 `⌘Q`,屏中央弹进度条 bezel,长按时长默认 **0.5 秒**(可调 **0.1 / 0.15 / … / 1.0 秒**,步进 0.05),提前松手则取消退出。
- **不做什么**:
  - 不接管 `⌘W`(防止误关窗口),暂未实现,如需后续追加。
  - 不接管非 QWERTY 布局的自定义触发键,默认按物理 Q 键(`keyCode 12`)拦截。
  - 登录自启**已支持**(见下方「通用约定 · 权限与自启」),但默认关闭,需用户在「设置」窗口手动开启。

## 通用约定

- macOS 13+，**当前构建目标为 Apple Silicon (`arm64`)**。Intel (x86_64) 通用二进制为待办项,见文末「后续可扩展方向」。
- Swift 5.9+
- 持久化:`UserDefaults`,Key 加 `MacExitLock.` 前缀
- 权限要求:
  - **辅助功能** —— `系统设置 → 隐私与安全性 → 辅助功能`。本工具用 `.defaultTap` 主动拦截并吞掉 `⌘Q`(修改事件流),属于"主动型 tap",按 Apple TCC 规则对应**辅助功能**权限。首次启动会自动弹出辅助功能授权框;授权后需**重启一次**本工具才生效。
  - **输入监控(Input Monitoring)不需要**:该权限只覆盖 `.listenOnly` 被动监听,本工具的主动型 tap 不依赖它。若系统或旧文档提及输入监控,以"只需辅助功能"为准。
- 登录自启:通过 `SMAppService.mainApp` 实现,以系统状态为唯一真值来源。在「设置」窗口勾选「登录时自动启动」即可,无需手动配置 LaunchAgent 或拖入「登录项」。
- **登录会话感知（快速用户切换）**:`CGEventTap` 与进度条窗口都绑定在「创建它的登录会话」上,不会跟随快速用户切换。因此本工具监听 `NSWorkspace` 的 `sessionDidResignActive / sessionDidBecomeActive` 通知(必须用 `NSWorkspace.shared.notificationCenter` 注册):
  - 会话**切出**时:立即取消长按计时 → **彻底拆除**事件 tap(移除 run loop source、禁用并释放 `CFMachPort`、置 nil)→ 挂起看门狗 → 置会话标志为「非活动」;此后任何路径(`syncTapState` / `applicationDidBecomeActive` / 看门狗)都不会重建 tap。
  - 会话**切回**时:重建 tap 与进度条窗口(旧 `NSWindow` 属于旧会话,不可复用)→ 恢复看门狗 → 按「总开关 + 排除列表」重新评估。
  - **启动顺序坑**:若本工具在非活动会话被拉起,`sessionDidResignActive` 会早于 `willFinishLaunching` 之后、`didFinishLaunching` 之前送达 —— 会话观察者因此在 `willFinishLaunching` 注册,且此阶段绝不创建 tap,等会话激活再建。
- **同类静默失效兜底**:监听 `NSWorkspace.didWakeNotification`(睡眠唤醒)与 `NSApplication.didChangeScreenParametersNotification`(显示器变化),触发同样的「拆除 + 重建」恢复路径(含进度条窗口几何重建)。
- **触发规则(必须持续长按)**:计时锚点为**按下 `⌘Q` 的那一瞬间**(在事件回调内同步记录,不受 UI 延迟影响);本轮一旦出现 `Q` 松手(或 `⌘` 松开)即**永久取消本轮**,绝不触发;触发前再校验「本轮从未出现松手 **且** 持续时长已达长按时长」。因此**连续快速点击 `⌘Q`(每次都不足长按时长)在结构上不可能触发退出** —— 必须真正按住到进度条走满。

## 诊断日志

面向真机复现问题的取数途径。日志同时写入文件与系统日志:

- **文件位置**:`~/Library/Logs/MacExitLock/diagnostic.log`(追加写,每条独立成行;超过约 1MB 时**按行**截断保留尾部完整行)。
- **获取方式**:点菜单栏 🔒 图标 → 菜单里选「**打开诊断日志**」,会自动在 Finder 中选中该文件,直接发回即可。
- **系统日志**:也可用 `log show --predicate 'process == "Mac退出锁"' --last 30m` 复查。
- **覆盖事件**(每条带毫秒级时间戳):
  - 会话 active / resign;
  - 事件 tap 的创建 / 销毁 / 启用 / 停用 / 被系统停用(`.tapDisabledByTimeout`、`.tapDisabledByUserInput`);
  - **每次收到 `⌘Q` keyDown / keyUp 时记录「当时会话是否活动 + 当时前台 App 的 bundleID」**(验证「非活动会话是否仍在吞键」的决定性证据);
  - 进度条 show / hide;长按 arming 开始 / 取消 / 确认退出;看门狗巡检结果。

## 验证方式

```bash
./build.sh             # release 模式,产物直接部署到 /Applications/Mac退出锁.app
./build.sh debug       # debug 模式
```

> 注:本机环境(Swift 6.3 + CommandLineTools 14)下 `swift build` 走的 SPM 链路存在 manifest 链接器 bug(PackageDescription 符号 ld 找不到),所以 `build.sh` **直接用 swiftc 编译**,不走 SPM。`Package.swift` 保留作开发约定参考(当前为注释状态)。

启动后:

1. 菜单栏出现 🔒 图标
2. 打开任意 App(如 Safari),按一下 `⌘Q` —— 屏幕中央弹进度条,松手后 App 不退出
3. 持续按住 `⌘Q` 直到进度条走满 —— App 真正退出

## 目录约定

- 源码统一放 `Sources/MacExitLock/`,由 `build.sh` 直接 `swiftc` 编译(因上述 SPM 本机链接器 bug,实际不走 SPM)
- 编译产物在 `.build/`,不纳入版本管理
- `build.sh` 用于把可执行文件打包成 `.app` 并签名、部署到 `/Applications`

## 文件索引

| 路径 | 类型 | 用途 |
|------|------|------|
| `Package.swift` | SPM 配置 | 开发约定参考(当前注释停用,实际编译走 `build.sh`) |
| `build.sh` | Shell 脚本 | swiftc 编译 + 打包 `.app` + 签名 + 部署 `/Applications` |
| `.gitignore` | Git 忽略 | SwiftPM 产物、Xcode 临时文件 |
| `Sources/MacExitLock/main.swift` | Swift 源 | App 启动入口 |
| `Sources/MacExitLock/AppDelegate.swift` | Swift 源 | 菜单栏 UI、生命周期、权限引导、排除列表策略、自启管理、**登录会话感知（快速用户切换）与唤醒/显示器变化恢复** |
| `Sources/MacExitLock/EventMonitor.swift` | Swift 源 | `CGEventTap` 拦截 + 长按倒计时状态机(核心);**会话感知的 tap 生命周期(彻底拆除 / 从零重建)** |
| `Sources/MacExitLock/HealthMonitor.swift` | Swift 源 | 看门狗:周期巡检 tap 健康,异常自动重启;**会话非活动期间跳过巡检** |
| `Sources/MacExitLock/DiagnosticLog.swift` | Swift 源 | 诊断日志:`~/Library/Logs/MacExitLock/diagnostic.log` 追加落盘 + `NSLog`,供非开发用户取回 |
| `Sources/MacExitLock/BezelWindow.swift` | Swift 源 | 屏幕中央进度条窗口(`BezelWindowController`) |
| `Sources/MacExitLock/Settings.swift` | Swift 源 | `UserDefaults` 偏好封装(总开关/时长/排除列表) |
| `Sources/MacExitLock/PreferencesWindow.swift` | Swift 源 | 「设置」窗口 + `PreferencesCoordinator` 协议(开关/时长/自启/排除列表) |
| `Sources/MacExitLock/Version.swift` | Swift 源 | 从 Info.plist 读取版本号 |

## 后续可扩展方向

- `⌘W` 误关窗防护(同 `⌘Q` 机制,独立开关) —— **未实现**
- 应用排除列表(白名单反面:前台时暂停保护) —— **已实现**(「设置」窗口管理,默认排除 `com.vmware.fusion`)
- 非 QWERTY 布局自定义触发键 —— **未实现**
- 登录自启 —— **已实现**(`SMAppService`,默认关闭,「设置」窗口开关)
- 偏好窗口(替换菜单栏菜单) —— **已实现**(`PreferencesWindow`)
- Intel (x86_64) 通用二进制支持 —— **待做**(`build.sh` 当前 `-target arm64-apple-macos13.0`,仅 Apple Silicon)
