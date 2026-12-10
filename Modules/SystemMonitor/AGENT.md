# AGENT.md — #08 系统监控模块

本文件是 `Modules/SystemMonitor/` 的模块级协作约定，修改前先读完。

## 1. 身份与接入

- `manifest.json`：`code = "08"`、`name = "系统监控"`、`symbol = "gauge.medium"`、`kind = "feature"`、`moduleClass = "SystemMonitorModule"`。
- 源文件：`SystemMonitorModule.swift`（模块类 + 三个 `StatusItemSpec`）、`SystemMetrics.swift`（三项采集）、`RingIcon.swift`（圆环绘制）、`SystemMonitorSettings.swift`（设置面板）。
- 编号 #07 已被占用后移除（HomePodConnect），**不复用**；本模块是 #08。子功能 #08-1/2/3 只在源码与文档区分，UI 只显示 `#08`。
- 模块类 `SystemMonitorModule`：`capabilities = [.settings, .statusItem]`（无 menu、无 lifecycle）。
  - **不实现 `statusItemSpec`**，改为实现 `statusItemSpecs`（数组，三个元素）。宿主 `App/ToolboxModule.swift` 的默认实现会把单图标模块的 `statusItemSpec` 包成数组，所以 #01 等旧模块无需改动。
  - 四个 spec 属性都显式标注可选类型（`: SettingsSpec?` 等），否则静默落协议扩展默认 `nil`（根 AGENT.md 第 12 行）。
- 三个图标的 key：`Preferences.systemMonitorCPUKey/GPUKey/RAMKey`，默认值全部 `true`（默认全开）。默认值常量在 `Preferences.swift`。

## 2. 宿主契约（跨模块，改动要谨慎）

- `App/StatusItemManager.swift` 的图标 key 是 `"\(module.code)#\(index)"`，`refreshAll` 里**倒序**创建图标——NSStatusBar 把新图标插到左侧，倒序才能让屏幕上的顺序与 `statusItemSpecs` 数组顺序一致（本模块顺序：CPU / GPU / RAM）。
- 动态刷新：`StatusItemSpec.imageProvider` 是 `((NSAppearance?) -> NSImage?)?`，宿主用**一个** Timer（`specs` 里最小 `refreshInterval`，本模块 1s）统一刷新所有动态图标，传参是 `item.button?.effectiveAppearance`。
  - ⚠️ 前景色必须用按钮的 `effectiveAppearance`，不能用 `NSApp.effectiveAppearance`：系统浅色模式 + 深色壁纸时菜单栏会变暗，两者不一致；用 `NSColor.labelColor` 会在深色菜单栏上画出黑字导致隐形。`RingIcon.foreground(for:)` 负责解析成黑 / 白。

## 3. 采集口径（`SystemMetrics.swift`）

- 三项合计约 0.054ms/次（实测），1s 采样不设独立定时器；三个图标共享 `SystemMetrics.shared.snapshot()` 的 0.4s 缓存，避免一轮里采三次。
- **CPU**：`host_processor_info(PROCESSOR_CPU_LOAD_INFO)`，所有核的 user+system+nice 之和 / 全部 tick；第一次调用无基准返回 0，靠 `&-` 防溢出。
- **GPU**：与腾讯柠檬 LemonStat 的 `McGpuInfo` 同口径——遍历全部 `IOAccelerator` 条目，读 `PerformanceStatistics` 字典的 `Device Utilization %`（老机型回退 `GPU Activity(%)`），除以 100，取多条目峰值。macOS 上这块字段是公开数据源，Stats.app / gpuinfo 都用。Apple Silicon 空闲基线约 48–50%（4K 输出更高），压测后需要十几秒回落——**这是真实现象，不是字段冻结，别再改成 IOReport**（IOReport 的 GPU UT 通道读数恒为 0 / 非法值，实测不可用）。
- **内存**：`host_statistics64` + `sysctl hw.memsize`。环长 B = (active+wired+compressed)/total（≈活动监视器「已用内存」）；尾段 = C − B，其中 C = (total−free−inactive−speculative)/total。颜色取 `sysctl kern.memorystatus_vm_pressure_level`（1 正常 / 2 警告 / 4 严重）。macOS 的 free 常年接近 0，所以**绝不能用 (total−free)/total 当占用率**（会永远显示 99%）。

## 4. 绘制（`RingIcon.swift`）

- 18×18pt，`@2x` 位图手绘（`NSBitmapImageRep`），环半径 7.5pt、线宽 2pt、起始角 90° 顺时针。
- 轨道 = 前景色 22% 透明；主弧 = 压力色；尾段 = 前景色（内存专用）；中间标签 = 窄体 6pt semibold compressed（实测 "RAM" 宽 10.1pt，13pt 内圆放得下）。
- `image.isTemplate = false`（彩色图标，系统不接管着色）。前景色由调用方按 appearance 传入。

## 5. 已知取舍

- 尾段（C−B）平时只有约 3% 弧长（1–2 像素），用户已确认接受"看不见也没关系"。
- 不做 tooltip 数值显示（用户按 X 方案：中间只有标签，数值靠环目测）。
- GPU / 内存的颜色阈值、CPU 阈值都是用户拍板值，不要自行调整。
