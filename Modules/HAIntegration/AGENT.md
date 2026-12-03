# Modules/HAIntegration —— #05 显示器接入

## 定位

把当前 Mac 的外接显示器接入 Home Assistant：MQTT 桥 + MQTT Discovery 自动注册实体，
配合 HA 的 **HomeKit Bridge（家庭辅助桥接）** 集成即可在 Apple 家庭 App / Siri 控制。
支持：亮度、音量；睡眠/唤醒已并入亮度滑条。用户语义：**电源开关本质上控制 Mac，显示器跟着 Mac 联动**——HomePod 语音命令始终落在 Mac 上的工具箱，由它注入用户活动点亮显示器，HomePod 不需要直连显示器。

## 文件

- `HADisplayBridge.swift`：MQTT 桥（Discovery 注册、命令执行、状态回报、睡眠断言）。
- `HAIntegrationModule.swift`：模块壳（menuSpec / settingsSpec / lifecycleSpec）+ 设置面板。
- 依赖 Core：`MQTTClient`（自研 MQTT 3.1.1，零第三方依赖）、`DisplayWake`（鼠标微动唤醒 +
  IOPM 断言）、`DDCController`（VCP 读写）、`LevelChannel`（0x10 / 0x62 码表）、`Preferences`。

## 实体与主题（前缀 `mactoolkit/display`）

| HA 实体 | 域 | 命令主题 | 动作 |
|---|---|---|---|
| 显示器亮度 | `light`（brightness 滑条） | `brightness/set`、`brightness/brightness_command` | 0 = 息屏；0→1~100 = 唤醒一次后 DDC 0x10 写亮度；非零之间 = 只调光 |
| 显示器音量 | `light`（brightness 滑条） | `volume/set`、`volume/brightness_command` | DDC 0x62 |

- **音量为什么用 light 域**：HA 的 HomeKit 桥不支持 `number` 域，light 的亮度滑条是
  家庭 App 里唯一能出现滑条的形态（用户确认要滑条，不要 media_player）。
- ON/OFF 语义：OFF = 该通道写 0；ON = 恢复上次非零值（`lastBrightness` / `lastVolume`）。
- Discovery 配置与状态均 `retain=true`，availability 主题 `mactoolkit/display/availability`。

## 睡眠/唤醒（并入亮度滑条）

- `DisplayWake.wakeDisplay()`：原地合成一对 mouseMoved 事件（移 1px 再复位），macOS 视为用户活动立即点亮屏幕，等价 `caffeinate -u`。
- `DisplayWake.sleepDisplay()`：IODisplayWrangler `IORequestDisplaySleep` 请求息屏（免 root），兜底 `pmset displaysleepnow`；两条路径的实机效果待联调确认。
- **DDC 0xD6 电源码不作电源通道**——显示器深度省电后 DDC 停止应答，有失联风险。
- `HADisplayBridge` 用 `isAsleep` 跟踪状态；唤醒后延迟 0.6s 再写 DDC（等显示器恢复应答），期间新命令取消旧写入；MQTT 回调统一切主线程。
- 旧独立 `switch`（`mac_display_power` / `mac_display_wake`）已删除，连接时发空 retain config 清理 HA 残留实体。

## 设置键（Preferences）

| 键 | 默认 | 说明 |
|---|---|---|
| `haDisplayEnabled` | `false` | 总开关；lifecycle 按它启停桥 |
| `haBrokerHost` / `haBrokerPort` | 空 / `1883` | broker 地址（空 = 不启动）；端口 1~65535 |
| `haBrokerUsername` / `haBrokerPassword` | 空 | 留空 = 匿名 |
| `haTargetDisplayKey` | 空 | 目标显示器 stableKey；空 = 第一台外接显示器 |
| `haKeepMacAwake` | `true` | 桥运行时挂 `PreventUserIdleSystemSleep` 断言，息屏后命令仍可送达 |

任一配置变化统一发 `Preferences.notifyHAConfigChanged()` → `.toolboxHADisplayDidChange`
通知 → 桥 `start()` 重建 / `stop()`。

## 设计决策（勿回退）

- **MQTT 而非内嵌 HTTP**：用户选型（2026-12-03）。事件驱动状态实时同步 + Discovery
  零配置，代价只是局域网内一条常驻 TCP + 心跳；HTTP 方案需手写 YAML 且状态靠轮询。
- **MQTT 客户端自研**（`Core/MQTTClient.swift`）：项目零第三方依赖的构建体系
  （裸 swiftc），只实现 QoS 0 / 明文 TCP / 自动重连（指数退避封顶 60s）/ keepalive。
  需要 TLS 时在 NWConnection 选项上扩展，不要引入 SPM 依赖。
- 音量/亮度走**裸 DDC**（`DDCController.readVCP/writeVCPOnly`），不复用 #03/#04 的
  16 档模型——HA 发来的是 0~100 连续值，套档位只会引入舍入抖动。

## 验证

- `./build.sh --modules all` 0 error / 0 warning。
- 功能联调（需真实 broker）：HA 端启用 Mosquitto（端口 1883，**不是 HA 网页 8123**）→ 设置面板填 broker 地址/端口/账号启用 → HA「设备与服务」出现 2 个 light 实体 → 亮度调到 0 息屏、调到非零唤醒并调光；音量滑条实时变化且家庭 App 状态同步。
- 排障看 `/tmp/mactoolkit_diag.log` 的 `MQTT` 行：连接失败 / CONNACK 拒绝（账号错）会分别记录。
- 设置面板必须走 `ObservableObject`（`@State` 宏在裸 swiftc 下不可用，见 Core/IgnoredAppsStore 注释）。
