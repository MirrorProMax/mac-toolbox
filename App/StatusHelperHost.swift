import AppKit

/// #07 的四个独立图标 helper App 的宿主侧管理。
///
/// macOS 27 把同一 App 的多个菜单栏图标视为一组，⌘ 拖动会一起动。拆成四个独立
/// bundle ID 的 helper App 后，系统视作四个独立图标，可各自 ⌘ 拖动排序 / 单独隐藏。
/// 本类只负责：把开关值镜像到共享 plist、拉起/回收四个 helper 进程。
final class StatusHelperHost {
    static let shared = StatusHelperHost()

    private var processes: [Process] = []
    private var observer: NSObjectProtocol?

    /// 四个 helper 在主 App bundle 里的相对位置（build.sh 负责放进去并签名）。
    private let helpersDir = "Contents/Library/LoginItems"

    private init() {}

    func start() {
        syncVisibility()
        launchAll()

        // 监听标准域变化再同步。写 plist 文件不会触发 didChangeNotification；
        // 若以后改回写 UserDefaults，务必幂等（只在不同才写），否则自激循环会卡死主线程。
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.syncVisibility() }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        self.observer = nil
        for process in processes where process.isRunning { process.terminate() }
        processes.removeAll()
    }

    /// 把标准域里用户已存的开关值写成共享 plist 供 helper 读取。
    /// 偏好键字符串不变——铁律成立；只是多了一份文件镜像。
    /// 写文件不触发 UserDefaults.didChangeNotification，不存在自激循环。
    private func syncVisibility() {
        let standard = UserDefaults.standard
        var values: [IndicatorKind: Bool] = [:]
        for kind in IndicatorKind.allCases {
            let key = kind.preferenceKey
            values[kind] = standard.object(forKey: key) != nil ? standard.bool(forKey: key) : true
        }
        StatusBridge.writeAll(values)
    }

    private func launchAll() {
        // Bundle.main.bundleURL 形如 .../Mac 工具箱.app/；helper 在 Contents/Library/LoginItems/。
        let dir = Bundle.main.bundleURL.appendingPathComponent(helpersDir)
        // NSStatusBar 把新图标插到最左，所以要让屏幕从左到右是设置页顺序
        // （CPU→GPU→RAM→TMP），必须倒序拉起（TMP→RAM→GPU→CPU）。2026-12-11 用户定。
        for kind in IndicatorKind.allCases.reversed() {
            let binary = dir.appendingPathComponent("StatusHelper-\(kind.rawValue).app")
                .appendingPathComponent("Contents/MacOS/StatusHelper")
            guard FileManager.default.fileExists(atPath: binary.path) else {
                NSLog("#07 helper 缺失：\(binary.path)")
                continue
            }
            // 直接用 Process 启动二进制：不走 LaunchServices，不会干扰主 App 生命周期，
            // 也不会因为 helper bundle 嵌在主 App 内而触发 "replace running app" 重启。
            let process = Process()
            process.executableURL = binary
            do {
                try process.run()
                processes.append(process)
            } catch {
                NSLog("#07 helper 启动失败 \(kind.rawValue): \(error)")
            }
        }
    }
}
