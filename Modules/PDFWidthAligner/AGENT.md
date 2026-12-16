# AGENT.md — #04 PDF 宽度对齐模块

本文件是 `Modules/PDFWidthAligner/` 的模块级协作约定。修改本模块前先读完。**本模块是原生实现，严禁把 Python / PyMuPDF / 外部脚本依赖加回来。**

## 1. 身份与接入

- `manifest.json`：`code = "04"`、`name = "PDF 宽度对齐"`、`symbol = "rectangle.on.rectangle.angled"`、`kind = "feature"`、`moduleClass = "PDFModule"`。
- 源文件白名单：`PDFAlignEngine.swift`、`PDFWidthAlignFeature.swift`、`PDFModule.swift`。**无历史独立构建残留**（没有 Package.swift / build.sh / main.swift）。
- 模块类 `PDFModule`：
  - `capabilities = [.fileHandling]`（**无 `.menu` / `.settings` / `.lifecycle`**）。
  - `fileHandlingSpec: FileHandlingSpec?` 是 `let` 无初值，在 `init()` 里赋 `FileHandlingSpec(features: [PDFWidthAlignFeature()])`。**显式标注可选类型**，否则静默落默认 `nil`（根 `AGENT.md` 第 12 行）。
  - **接收区域开关归属 App 层**（2026-12-16 按用户要求改）：接收区域是所有文件类功能共用的 App 组件，「拖动文件时显示」开关放在 `App/ToolboxGeneralSettingsView.swift` 的「文件投放区」Section（与「悬停自动关闭」同级），绑定 `Preferences.dropZoneAutoShowKey`。#04 不持有菜单 / 设置能力——**宿主因此对 #04 走 `else if .fileHandling` 兜底**，菜单显示「#04  PDF 宽度对齐 · 拖入文件…」，点它展开接收区域。
  - **#04 仍出现在设置窗口左侧功能列表**（2026-12-16 用户要求「哪怕没有设置也要显示」）：`ToolboxSettingsView.modules` 用 `ModuleRegistry.shared.modules`（全部模块），不再按 `.settings/.browserExtension` 过滤；点进去走 `capabilityPane` 的兜底显示空状态。新增功能即便没有设置项也自动列出。
  - **不要**把 `menuSpec` / `settingsSpec` 或接收区域开关加回本模块——层级错误会被用户退回。
- 宿主链路（两个入口能展开接收区域）：①**开始拖动文件时**全局 `DragSessionWatcher`（轮询 drag pasteboard 的 changeCount）自动展开——**受 App 层「拖动文件时显示」开关控制**（`Preferences.dropZoneAutoShowKey`，默认开）；②直接拖到工具箱图标上。接收区域本身**可拖动**（`isMovableByWindowBackground`，已可见时 `show` 不重新定位）。松手落入 → `FileFeatureRegistry.available(for:)`（对 `allFileFeatures()` 逐个调 `accepts`）→ 功能选择弹窗 → `MenuBarController.run(feature:urls:)` → `feature.run(urls, then:)`，结果用 `NSAlert` 呈现。
- 构建：`build.sh` 必须链接 `-framework PDFKit`（当前链接列表已含）；引擎只用 `Foundation / AppKit / CoreGraphics / PDFKit`。

## 2. 设置面板与功能入口（`PDFModule.swift` / `PDFWidthAlignFeature.swift`）

- 本模块**无设置面板**（2026-12-16 起）：原 `PDFSettings` 仅含接收区域开关，已随开关迁到 App 层一并移除。输出命名规则 `原名_对齐宽度.pdf`、同名跳过仍按引擎约定执行，不再在 UI 展示（2026-12-02 起本就不展示「运行状态 / 已就绪」之类填充信息）。
- `PDFWidthAlignFeature: FileFeature`：`id = "pdf-width-align"`、`title = "PDF 宽度对齐"`、`symbolName`、`detail`。
  - `accepts(_:)`：只要有一个条目是目录或扩展名为 `pdf`（大小写不敏感）就作为候选；**实际过滤在引擎里完成**，这里故意宽松。
  - `run(_:then:)`：`DispatchQueue.global(qos: .userInitiated).async` 调 `PDFAlignEngine.process(paths:)`（默认 suffix、`force:false`），回主线程按 `failed/ok/skipped` 组合给 `.ok/.error`（`FileFeatureResult`）；全跳过且有失败 → `.error("PDF 宽度对齐未成功", ...)`。

## 3. 核心算法（`PDFAlignEngine.swift`，约 270 行）

- 结果模型 `Outcome`：`total/ok/skipped/failed/preview/details`；`displayText` = summary + 前 12 条预览，超出提示「详见日志」。
- 常量：`defaultSuffix = "_对齐宽度"`；`skipDirNames = .git/.svn/.hg/__pycache__/node_modules/.workbuddy`；日志 `~/Library/Logs/PDF宽度对齐.log`（追加写，失败才覆盖）。
- `process(paths:suffix:force:)`：`collectPDFs` → 逐文件 `alignOne` → 计数（✓/–/✗）→ `writeLog`，**始终返回 Outcome 不抛异常**。
- `collectPDFs`：路径 `expandingTildeInPath`；目录用 `FileManager.enumerator` 递归（`.skipsHiddenFiles`、`.skipsPackageDescendants`），跳过 `skipDirNames` 中任一组件；只收小写 `pdf`；**跳过文件名以 `_对齐宽度` 结尾者（防套娃）**；用 `standardizedFileURL.path` 去重；按 `localizedCaseInsensitiveCompare` 排序。
- 输出命名：与源文件同目录，`<原名> + "_对齐宽度" + ".pdf"`；`force=false` 时已存在输出直接 `.skip`（UI 未暴露 force）。
- `alignOne`：`PDFDocument(url:)` 失败抛「无法打开 PDF」；加密 → `.encrypted`；0 页 → `.empty`；逐页 `renderSize` 取 `maxWidth`（≤0 → `.empty`）；新建 `PDFDocument`，每页 `factor = maxWidth / width`、`targetHeight = height * factor`（等比）。
- `render(page:width:height:factor:)`（原生 CG/PDFKit 细节）：`page.pageRef` + `NSMutableData` + `CGDataConsumer` + `CGContext`；`beginPDFPage` → **`context.scaleBy(x: factor, y: factor)`** → `context.drawPDFPage(ref)` → `endPDFPage` → `closePDF` → `PDFDocument(data:)`。
  - **必须 `beginPDFPage`/`endPDFPage`**，漏掉会得到空 PDF（历史 bug）。
  - `CGDataConsumer.data` 不可用，需单独持有 `NSMutableData`。
  - 链接注释：只保留 `PDFAnnotationSubtype.link`，按 factor 缩放 `bounds`，复制 `url`；有 `destination` 则缩放 `point` 生成 `PDFDestination`。其他类型注释不保留。
- `renderSize(of:)`：`page.bounds(for:.mediaBox)`，`rotation % 360` 为 90/270 时宽高互换——旋转页以**渲染后宽度**参与最宽页比较。
- 保留文档元数据：`doc.documentAttributes` 非空则写到结果文档。
- 原子写：临时名 `<原名>.__align_tmp__.pdf`（`defer` 清理）→ `write(to:)` → 目标存在用 `replaceItemAt(..., .usingNewMetadataOnly)`，否则 `moveItem`。
- 状态：`.encrypted` → failed「文件已加密」；`.empty` → failed「无页面」；单页渲染失败抛错计 failed。

## 4. 权限、依赖与验证

- **无辅助功能需求**（纯文件处理）；无网络、不上传；偏好/状态只写本机日志。
- 依赖 Core：`SettingsUI`（若面板用到）、无其他模块交叉引用。宿主提供 `FileFeature` 协议与拖放容器。
- 验证：`./build.sh --modules 07`、`--modules 01,07`、`--modules all` 0 error/0 warning；端到端：拖入 PDF/文件夹 → 各页按最宽页等比对齐、输出 `_对齐宽度.pdf`、内容完整、链接与元数据保留、旋转页正确、已存在输出跳过、重复路径只处理一次、再次拖入生成文件不会套娃、日志可读。
- 脱敏红线见仓库根 `AGENT.md` 第 2 节。
