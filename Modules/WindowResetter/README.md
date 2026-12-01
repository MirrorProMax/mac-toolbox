# 窗口复位器 · WindowResetter

一个 macOS 菜单栏小工具：**左键点一下**把当前焦点窗口按规则摆正，**再点一下**在「宽模式」与「窄模式」之间切换。每个 App 各自记住自己的模式。

纯 Swift + AppKit / SwiftUI，无第三方依赖，不联网、不收集数据。

## 功能

**复位 / 切换**

- 窗口已摆正在当前模式 → 切换到另一种模式；否则先按当前模式摆正（最后无条件居中收尾）。
- **宽模式**：接近全屏的宽矩形，上下铺满可见区，左右按「台前调度 / 左右预留」留边，并由「最小宽度」保底。
- **窄模式**：宽度为屏幕宽度的一半（可切换为屏幕高度），上下铺满可见区并水平居中。
- **竖屏自适应**：屏幕高 > 宽时一律使用统一全宽布局，不区分模式、左右不预留。
- **多显示器**：始终按窗口所在屏幕计算布局。
- **平滑变化**：窗口移动与拉伸在设定的毫秒数内平滑完成。

**自适应居中**（常驻服务，独立于点击复位）

- 首次激活窗口时居中；手动把窗口固定到某一侧后不再打扰，拖回中心或触发磁吸后恢复。
- 窗口跨屏拖动时，**等松开鼠标后**才居中到新屏幕。
- 已居中的窗口被拉伸时保持中心（类似按住 Option 拉伸）；垂直方向降频，且系统边缘动画期间完全不写窗口几何。
- 拖进 / 拖出中心磁吸范围（默认占可见区宽 / 高的 8%，可在设置里调）各触发一次触控板反馈，进入后松手吸附到中心。
- 双击窗口上 / 下 / 左 / 右任意一边后，系统只把那一端顶到屏幕边缘，本工具会把另一端也补齐到对侧边缘（垂直铺满高度或水平铺满宽度，另一轴保持不变）。
- 控制中心、通知中心、菜单栏菜单、系统级搜索等临时浮层，以及**未列入「忽略的 App」列表的小窗口**按面积分别排除：不超过「忽略自适应居中的窗口面积」时不自动居中，不超过「忽略复位的窗口面积」时不复位，两个阈值可独立设置。
- **忽略的 App**：可按 App 单独关闭「自适应居中」或「复位」，勾选哪个哪个就不生效；列表中的 App 是显式设定，优先级高于上面两个按窗口面积的阈值（列表里的条目不受面积限制）。默认内置 iPhone 镜像（`com.apple.ScreenContinuity`）：只忽略复位，自适应居中照常生效。

## 系统要求

- macOS 13.0 或更高
- 「辅助功能」权限（系统设置 › 隐私与安全性 › 辅助功能）
- 发布版为 Universal 二进制，Apple Silicon 与 Intel Mac 通用
- 仅源码构建需要 Swift 工具链（Xcode 或 Command Line Tools）

## 下载安装（推荐）

到 [GitHub Releases](https://github.com/your-org/window-resetter/releases) 下载最新版：

下载文件使用 ASCII 文件名，与 `SHA256SUMS.txt` 中的名称一致，可直接校验。

| 文件 | 说明 |
| --- | --- |
| `WindowResetter-<版本>.dmg` | 推荐：打开后把 App 拖进「应用程序」 |
| `WindowResetter-<版本>.zip` | 解压后把 App 拖进「应用程序」 |
| `SHA256SUMS.txt` | 校验下载完整性：`shasum -a 256 -c SHA256SUMS.txt` |

1. 把 `窗口复位器.app` 放进「应用程序」文件夹。
2. **首次打开**：本项目是个人开源工具，**默认发布版本**未使用 Apple Developer ID 签名与公证，macOS 会提示「无法验证开发者」。在访达中**右键点击 App → 打开 → 打开**；若仍被拦截，到「系统设置 › 隐私与安全性」点「仍要打开」，或执行 `xattr -dr com.apple.quarantine "/Applications/窗口复位器.app"` 移除隔离属性。这一步只需做一次，不是文件损坏；放行后 macOS 会把 App 记为安全性例外，之后双击即可正常启动。若 Release 由已启用公证的流程生成，首次只会弹一次「确定打开？」确认，点「打开」即可。若不想做这一步，可用下方的「终端一键安装」。
3. 首次启动后，在「系统设置 › 隐私与安全性 › 辅助功能」勾选「窗口复位器」，否则无法读取 / 调整窗口。
4. 之后它常驻菜单栏：左键复位 / 切换窗口，右键打开设置、关于、退出。

### 不想手动放行？用终端一键安装（免费）

浏览器会为下载文件写入「来自互联网」的隔离属性，首次打开才需要放行；`curl` 下载不会写入该属性，安装后双击即可直接启动。把下面整段复制到「终端」执行：

```bash
V=1.1.0
B="https://github.com/your-org/mac-toolkit/releases/download/window-resetter-v$V"
D=$(mktemp -d)
(
  cd "$D" &&
  curl --http1.1 --retry 2 -fsSLO "$B/WindowResetter-$V.zip" &&
  curl --http1.1 --retry 2 -fsSLO "$B/SHA256SUMS.txt" &&
  grep "WindowResetter-$V.zip" SHA256SUMS.txt | shasum -a 256 -c - &&
  ditto -x -k "WindowResetter-$V.zip" . &&
  mv "窗口复位器.app" /Applications/ &&
  open "/Applications/窗口复位器.app"
)
```

发新版时把 `V` 改成对应版本号即可。命令会先校验 SHA256，再解压并放入「应用程序」。**已安装旧版的话，请先退出 App 并把旧版拖到废纸篓**再执行。装完仍需按上方第 3 步授权「辅助功能」。

> Apple 未承诺隔离属性的行为长期不变；万一系统仍提示拦截，右键 → 打开 → 打开一次即可，放行后系统会记住例外，之后双击正常。

开发者也可以 `git clone` 后执行 `./build.sh` 本地编译，本地产物同样不会被拦截。

## 构建与运行

```bash
git clone https://github.com/your-org/mac-toolkit.git
cd mac-toolkit/Modules/WindowResetter
./build.sh                  # 按本机架构编译，日常开发用
# ./build.sh --universal   # 发布用：编 arm64 + x86_64 双架构
open "build/窗口复位器.app"
```

也可以用 Xcode 打开 `WindowResizer.xcodeproj` 直接 Build & Run。

`build.sh` 会依次：`swiftc` 编译全部 `.swift`（加 `--universal` 时分别编 arm64 / x86_64 再用 `lipo` 合并）→ 组装 `.app` → 用本地证书 `WindowResetterSigning` 签名（证书不存在时回退 ad-hoc 签名）。产物在 `build/`，已加入 `.gitignore`。若希望签名身份稳定、避免每次替换应用后重新授权，可在「钥匙串访问」中自建代码签名证书并命名为 `WindowResetterSigning`。

首次运行请在「系统设置 › 隐私与安全性 › 辅助功能」中勾选本应用；重新签名或替换 `.app` 后，macOS 可能要求重新授权。

### 授权弹窗反复出现？先分清两种原因

「窗口复位器想控制此 Mac 并访问你的数据」是 macOS 的**辅助功能授权请求**，只在 App 尚未获得当前账户授权时弹出。反复出现有两类互不相同的原因，处理方式不同：

1. **同一账户内每次重新编译都要重新授权** —— 根因是 ad-hoc 签名：每次编译的签名指纹（CDHash）都变，macOS 当成「一个新 App」，旧授权不继承。解决方法是让所有构建都用**同一个本地代码签名证书** `WindowResetterSigning` 签名（本项目的 `build.sh` 检测到该证书会自动使用）。验证方法：连续编译两次，`codesign -d --verbose=4 build/窗口复位器.app | grep CDHash` 的哈希应保持一致。注意：**另建一个同名但不同私钥的证书、或从别的电脑拷贝同名证书，都不算同一个身份**，同样会触发重新授权——每台开发机各自建好自己的证书，且只用本机的证书签本机的构建。
2. **切换 Mac 登录账户后弹出的授权请求** —— 这是 macOS 的系统机制：**辅助功能授权按账户隔离**，每个账户第一次打开这个 App 都必须各自授权一次，无法从 App 代码或签名层面免除。固定签名能保证「每个账户授权一次后，之后重新编译不再重复弹」，但不能免去新账户的首次授权。

> 排查「点击没反应 / 又弹授权窗」时的顺序：① 确认当前跑的是不是刚编译的 `build/` 版本（而不是 `/Applications` 里的旧版）；② 确认它的签名证书是不是本机那把 `WindowResetterSigning`（`codesign -d -r- <app>` 看 `certificate root/leaf` 哈希）；③ 最后才排查代码逻辑。

> 默认 Bundle ID 为 `com.example.mactoolkit.windowresetter`，是示例域名。正式分发前请改为自己的反向域名：`build.sh` 的 `BUNDLE_ID` 与工程文件的 `PRODUCT_BUNDLE_IDENTIFIER` 需同步修改。注意更换 Bundle ID 会启用一套新的 `UserDefaults` 偏好。

## 发布者：启用自动公证（可选）

默认发布的是本地自签 / ad-hoc 签名版本，下载者首次打开需手动放行一次。若要做到「下载后双击即可打开」，需加入 Apple Developer Program（中国大陆个人会员 ¥688/年），用 **Developer ID Application** 证书签名并提交 Apple 公证。

在仓库 Settings → Secrets and variables → Actions 中配置以下 6 项：

| Secret | 内容 |
| --- | --- |
| `APPLE_SIGN_IDENTITY` | 证书全名，形如 `Developer ID Application: 姓名 (TEAMID)` |
| `APPLE_CERTIFICATE_P12` | 该证书连私钥导出的 `.p12`，base64 编码后的单行文本 |
| `APPLE_CERTIFICATE_PASSWORD` | 导出 `.p12` 时设置的密码 |
| `APPLE_API_KEY` | App Store Connect API Key 的 `.p8` 文件全文（含 BEGIN / END 行） |
| `APPLE_API_KEY_ID` | Key ID |
| `APPLE_API_ISSUER` | Issuer ID |

六项齐全时，`.github/workflows/release.yml` 会自动：用 Developer ID 签名（`--options runtime --timestamp`）→ `notarytool` 分别公证 `.app` 与 DMG → `stapler` 装订票据 → `spctl` 校验 → 最后才生成 `SHA256SUMS.txt` 并发布。**缺任意一项会自动降级**为原来的自签流程，发版不会失败。

细节：ZIP 无法直接 staple，流程是先装订 `.app` 再打包 ZIP；签名身份变更后「辅助功能」授权需重新勾选一次；Bundle ID 无需修改，公证不要求自有反向域名。

## 使用

| 操作 | 效果 |
| --- | --- |
| 左键点击菜单栏图标 | 复位 / 切换当前焦点窗口 |
| 右键点击菜单栏图标 | 菜单：设置 / 关于 / 退出 |

设置界面按运行时逻辑优先级排列；把光标停在任意选项上约一秒即可看到说明。

| 设置项 | 默认值 | 说明 |
| --- | --- | --- |
| 开机自动启动 | 关 | 随登录启动（设置里单独一个分组） |
| 忽略自适应居中的窗口面积 | 240000 | 面积 ≤ 该值的小窗口不参与自适应居中；与复位阈值互相独立，设置里和复位阈值同属一个独立分组，`0` = 不启用 |
| 忽略复位的窗口面积 | 240000 | 面积 ≤ 该值的小窗口不参与手动复位 / 切换模式；`0` = 不启用 |
| 忽略的 App | iPhone 镜像 | 每行两个复选框，勾选 = 该功能对此 App 不生效；可从运行中的 App 或磁盘 `.app` 添加 / 移除。列表里的条目不受上面两个面积阈值限制 |
| 自适应居中 | 开 | 上方列出的常驻行为 |
| ├ 吸附率 | 8% | 中心磁吸范围占可见区宽 / 高的百分比，范围 `1~20`；越大越容易吸住 |
| └ 震动强度 | 强 | 轻 / 中 / 强三档，需触控板 |
| 竖屏自适应 | 关 | 竖屏时使用统一全宽布局 |
| 窄窗口模式 | 屏幕宽度的一半 | 也可选「屏幕的高度」 |
| 最小宽度 | 1710 | 宽模式宽度下限，优先级高于「左右预留」；`0` = 不限制 |
| 台前调度检测 | 开 | 仅当系统台前调度开启时才左右留边 |
| ├ 左右预留 | 245 | 整数，左右各预留该值，范围 `0~10000` |
| 平滑变化 | 开 | 开启后窗口变化在设定时长内平滑完成 |
| └ 动画时长 | 200 毫秒 | 有效范围 `16~60000` |

**关于单位**：界面上的长度 / 面积数字都按 macOS 的**逻辑分辨率（点 pt）**计算 —— `NSScreen.frame` / `visibleFrame` 与辅助功能 API 的 `AXPosition` / `AXSize` 都在点空间，**无需换算**。Retina 屏 `backingScaleFactor = 2` 时 1 点 = 2 物理像素。

## 实现要点

- 窗口读写走 Accessibility API（`AXUIElement` / `AXPosition` / `AXSize`），坐标按 Cocoa 左下原点与屏幕 `visibleFrame` 换算。
- 布局与「是否已摆正」共用同一个 `targetFrame`；是否翻转模式最终看**窗口中心**是否落在目标布局的中心范围（容差 2 点）。
- 「自适应居中」以 60ms 轮询配合全局鼠标事件实现，每窗口一份内存记录；系统浮层与系统垂直动画期间不写窗口几何。
- 偏好存 `UserDefaults`（域 `com.example.mactoolkit.windowresetter`），运行期无网络请求、无文件写入。详见 [PRIVACY.md](PRIVACY.md)。

## 已知限制

- 依赖「辅助功能」权限。macOS 不允许通过辅助功能 API 拦截系统拖动 / 拉伸，因此居中补偿是事后写回，会有一个轮询间隔内的极短位移。
- 辅助功能授权按 Mac 账户隔离：切换账户后需在新账户里各自授权一次（macOS 系统机制，无法免除）。登录后自动启动的 App 若未授权，会弹出授权请求属正常现象。
- 「台前调度检测」通过读取系统偏好 `com.apple.WindowManager GloballyEnabled` 判断，属于非公开接口行为，未来 macOS 版本可能变化。
- 触控板反馈需要相应硬件；无 Force Touch 时可能完全无感。
- 部分 App 会夹断窗口尺寸或拒绝 AX 写入，此时以实际尺寸做居中兜底。

## 许可证

[MIT](LICENSE) © 2026 your-org
