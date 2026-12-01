import SwiftUI
import AppKit

/// 「例外 App」列表的共享 UI。01 复位与 02 自适应居中各传自己的 feature：
/// 列表里出现的 App 就是该功能不生效的对象，加减即开关，不再需要复选框列。
struct IgnoredAppsSection: View {
    let feature: IgnoreFeature
    @ObservedObject private var store = IgnoredAppsStore.shared

    private var visibleApps: [IgnoredApp] {
        store.apps.filter { store.isIgnored($0, for: feature) }
    }

    private var addCandidates: [IgnoredApp] {
        let existing = Set(visibleApps.map(\.bundleID))
        let selfID = Bundle.main.bundleIdentifier ?? ""
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> IgnoredApp? in
                guard let id = app.bundleIdentifier, !id.isEmpty, id != selfID,
                      !existing.contains(id) else { return nil }
                return IgnoredApp(bundleID: id, name: app.localizedName ?? id,
                                  skipAdaptiveCenter: false, skipReset: false)
            }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        if visibleApps.isEmpty {
            Text("暂无例外 App")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(visibleApps) { item in
                HStack(spacing: 8) {
                    Text(item.name)
                        .lineLimit(1).truncationMode(.tail)
                        .help(item.bundleID)
                    Spacer(minLength: 12)
                    Button {
                        store.remove(feature, for: item.bundleID)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("移除：恢复对该 App 生效")
                }
            }
        }

        Menu {
            if addCandidates.isEmpty {
                Text("当前没有可添加的运行中 App")
            } else {
                ForEach(addCandidates) { app in
                    Button(app.name) { store.add(app, for: feature) }
                }
            }
            Divider()
            Button("从 .app 文件选择…") { addFromFile() }
        } label: {
            Label("添加例外 App", systemImage: "plus")
        }
        .help("添加后该功能对该 App 不生效；移除即恢复")
    }

    private func addFromFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择一个 App，加入例外列表"
        panel.prompt = "添加"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: url.path)
        store.add(IgnoredApp(bundleID: id, name: name,
                             skipAdaptiveCenter: false, skipReset: false),
                  for: feature)
    }
}
