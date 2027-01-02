# #03 退出锁

拦截 `⌘Q`，需要持续长按才真正退出前台 App，防止误触。

## 机制

- CGEventTap `.cghidEventTap` + `.headInsertEventTap` + `.defaultTap`（主动型，需「辅助功能」权限，不需要「输入监控」）。
- 只拦纯 `⌘Q`（物理键码 12），排除 Shift/Option/Control；长按默认 0.5s（0.1~1.0s 可调），提前松手取消。
- 三重闸门保证持续长按：`armStartTime`、`sawQKeyUpSinceArm`、`confirmQuit` 校验时长；Q 的 keyUp 不吞。
- 屏幕中央进度浮层 `BezelWindow`（240×90，`.floating`，不含 `.canJoinAllSpaces`）。
- 看门狗每 30s 巡检 tap 健康，连续 2 次异常自动重启。
- 会话失活/唤醒/屏幕参数变化会拆装 tap 与浮层；前台命中例外 App 或受保护 App（`com.apple.finder`）时放行。

## 设置与诊断

- 设置并入工具箱总设置窗口 #03：开关、长按时长、例外 App、打开诊断日志。
- 诊断日志：`~/Library/Logs/MacExitLock/diagnostic.log`（上限 1MB 按行截断），菜单项「打开诊断日志」在 Finder 中选中。

## 验证

`./build.sh --modules 06` 或 `./build.sh --modules all`。运行后确认：长按 ⌘Q 走满进度才退出、快速连点不退出、`⌘⇧Q` 正常、单独按 Q 不失灵、例外 App 前台时不拦截。
