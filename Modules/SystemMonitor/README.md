# #07 系统监控

菜单栏用四个独立圆环图标实时显示系统占用，每个图标有独立开关，默认全开。四个子功能按 `#07-N` 编号沟通，编号 = 设置面板选项卡顺序（选中页存 `settingsTab.07`）：

- **#07-1 CPU 占用率**（图标标签 `CPU`）——所有核心的 user+system+nice / 全部 tick。
- **#07-2 GPU 占用率**（`GPU`）——IOAccelerator 的 `Device Utilization %`。
- **#07-3 内存压力**（`RAM`）——环长 = 内存占用率，颜色 = 系统压力等级。
- **#07-4 芯片温度**（`TMP`）——彩色弧到最低温、白色尾段延伸到最高温，颜色按最高温。

## 四个图标 = 四个独立 App

macOS 27 把同一 App 的多个菜单栏图标视为一组，⌘ 拖动会一起动。因此四个圆环拆成四个独立 helper App，bundle ID 为 `com.example.mactoolbox.status.{cpu|gpu|ram|temp}`；系统视作四个独立图标，可各自 ⌘ 拖动排序、各自隐藏，位置由各自 `autosaveName` 记住。

- helper 放在主 App 的 `Contents/Library/LoginItems/StatusHelper-{kind}.app`，由主 App 用 `Process` 拉起 / 回收；四个进程共用一份二进制，靠 bundle ID 尾缀决定画哪个圆环。
- 开关真相源是 `~/Library/Application Support/MacToolbox/status-visibility.plist`，helper 每帧读取决定显隐；本机自签名（无 team ID）下 App Group 容器不生效，不要改回 App Group。
- 点击图标（左 / 右键）激活主 App，弹出 #07 设置面板并停在对应页签。
- 设置面板只有四个选项卡，每页一个「启用」开关，开关偏好键为 `systemMonitorCPU` / `systemMonitorGPU` / `systemMonitorRAM` / `systemMonitorTemp`；GPU 页另有「取最近 N 次」输入（默认 3 次，范围 1–10），偏好键 `systemMonitorGPUAverage`，同样镜像到共享 plist。

## 显示规则

- 圆环长度 = 占用率；颜色 = 压力：绿 < 60%、橙 60–85%、红 > 85%。
- GPU 阈值更高（橙 70% / 红 90%）：桌面合成本身就常年占用 40–50%，4K 输出下更高。
- GPU 每秒采样一次，显示值取最近 N 次原始读数的平均（默认 3 次＝最近 3 秒，设置页可改 1–10 次）；凑够 3 次后滚动，前两次按已有样本显示。
- 内存项颜色取系统压力等级（正常 / 警告 / 严重），与环长的占用率是两套口径，可能出现「环快满了但仍是绿色」。
- 内存环末尾有一段前景色尾段 = 可回收的边缘部分，通常很细。
- 温度环借用「主弧 + 尾段」结构：彩色主弧 = 最低温（量程 0–100°C），白色尾段从最低温延伸到最高温，一眼能同时看到最冷和最热两个点；颜色按最高温（绿 < 60°C / 橙 60–80°C / 红 > 80°C）。
- 环中间的标签用窄体 6pt；前景色跟随菜单栏按钮的实际外观（黑 / 白），因为系统浅色模式下菜单栏可能因深色壁纸自动变暗。
- 圆环以动画平滑过渡到实际值：GPU 每秒采样一次（CPU / 内存 0.4s 去抖、温度 1s 后台），显示值按指数平滑（时间常数 0.15s，约 0.45s 收敛）以 30fps 逐帧逼近，每次采样后约 0.45s 贴合、不会硬跳。内存压力等级是离散值，不参与插值。

## 隐私与权限

CPU/GPU/内存三项来自系统公开的 Mach / IOKit 接口；温度走 IOHID 温度传感器（Apple Silicon 无公开温度 API，业界工具同口径的私有接口，只读）。全部**不需要辅助功能授权、不需要 root、不采集任何用户内容**。CPU/GPU/内存合计约 0.05ms；温度全扫 40 节点约 42ms，放在后台队列每秒采集一次，主线程只读缓存，不阻塞界面。

## 构建

由根 `build.sh` 统一构建；本模块 `manifest.json` 的 `kind = feature`，`--modules 07` 可单独打包（会一并编译并内嵌四个 helper App）。核心采集代码不与其它模块互相引用。更多实现约定见本目录 `AGENT.md`。
