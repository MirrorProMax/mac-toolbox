import SwiftUI
import AppKit

/// #01-2 设置页底部的「App 模式记录」列表：统一管理所有已记录的 App 状态。
/// - 三态枚举：宽 / 窄 / 忽略（2026-12-07，吸收原「例外 App」列表的 skipReset）；
///   未记录的 App 一律按默认宽模式处理（无缺省值）。
/// - 行内 Picker 可直接改写三态；行尾减号删除记录（删除即回落宽模式）。
/// - 忽略态 = 复位（#01-2）与激活对齐（#01-3）都不介入。
/// - 手动添加走「添加 App」菜单（运行中的常规 App）或「选择 App…」（NSOpenPanel），
///   新记录默认宽模式。模式记忆本身由复位按钮自动维护，手动增删是低频兜底。
struct AppModeListSection: View {
    @ObservedObject private var model = AppModeListModel.shared

    var body: some View {
        if model.entries.isEmpty {
            Text("没有已记录模式的 App")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(model.entries, id: \.bundleID) { entry in
                AppModeRow(bundleID: entry.bundleID)
            }
        }

        AppModeAddMenu()
    }
}

// MARK: - 数据模型

/// 模式记录的内存镜像。`setWindowMode` / `removeWindowMode` 都会发
/// `.toolboxWindowModeDidChange`，这里收到即重扫 UserDefaults，列表永远如实。
final class AppModeListModel: ObservableObject {
    static let shared = AppModeListModel()
    struct Entry {
        let bundleID: String
        let record: AppModeRecord
    }
    @Published private(set) var entries: [Entry] = []
    private var observer: NSObjectProtocol?

    private init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: .toolboxWindowModeDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func refresh() {
        entries = Preferences.allWindowModes().map {
            Entry(bundleID: $0.bundleID, record: $0.record)
        }
    }
}

// MARK: - 单行

/// 一条模式记录：图标 + 名称 + 三态 Picker（宽/窄/忽略）+ 删除。
/// 每行独立 View，Picker 直接读写 `Preferences`，无需经过列表模型。
private struct AppModeRow: View {
    let bundleID: String

    private var record: Binding<AppModeRecord> {
        Binding(
            get: { Preferences.appModeRecord(for: bundleID) },
            set: { Preferences.setAppModeRecord($0, for: bundleID) })
    }

    /// App 显示名与图标：按 bundleID 反查；查不到（已卸载）时退化为 bundleID 本身。
    private var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
    private var displayName: String {
        if let url = appURL {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID
    }
    private var icon: NSImage {
        if let url = appURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            Text(displayName)
                .lineLimit(1).truncationMode(.tail)
                .help(bundleID)
            Spacer(minLength: 12)
            Picker("", selection: record) {
                Text("忽略").tag(AppModeRecord.ignored)
                Text("宽").tag(AppModeRecord.wide)
                Text("窄").tag(AppModeRecord.narrow)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Button {
                Preferences.removeWindowMode(for: bundleID)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("删除记录后回落为默认宽模式")
        }
    }
}

// MARK: - 手动添加

/// 「添加 App」菜单：运行中的常规 App（未记录的）+ 「选择 App…」。
/// 新记录默认宽模式；要窄就在行内 Picker 上切（与复位按钮的记忆口径一致）。
private struct AppModeAddMenu: View {
    private var candidates: [(id: String, name: String)] {
        let existing = Set(Preferences.allWindowModes().map(\.bundleID))
        let selfID = Bundle.main.bundleIdentifier ?? ""
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let id = app.bundleIdentifier, !id.isEmpty, id != selfID,
                      !existing.contains(id) else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    var body: some View {
        Menu {
            if candidates.isEmpty {
                Text("没有可添加的 App")
            } else {
                ForEach(candidates, id: \.id) { item in
                    Button(item.name) { add(bundleID: item.id) }
                }
            }
            Divider()
            Button("选择 App…") { addFromFile() }
        } label: {
            Label("添加 App（默认宽模式）", systemImage: "plus")
        }
        .help("手动补一条记录；要忽略某个 App 就在行内切「忽略」。一般不需要，复位按钮会自动记忆")
    }

    private func add(bundleID: String) {
        Preferences.setWindowMode(.wide, for: bundleID)
    }

    private func addFromFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择要记录模式的 App（默认宽模式）"
        panel.prompt = "添加"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        add(bundleID: id)
    }
}
