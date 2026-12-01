import SwiftUI
import AppKit

/// 「忽略的 App」列表的共享 UI：01 复位与 02 自适应居中的设置面板都复用它。
/// - `features` 决定显示哪几列复选框，因此每个模块只看到与自己相关的列。
struct IgnoredAppsSection: View {
    let features: [IgnoreFeature]
    @ObservedObject private var store = IgnoredAppsStore.shared

    private var addCandidates: [IgnoredApp] {
        let existing = Set(store.apps.map(\.bundleID))
        let selfID = Bundle.main.bundleIdentifier ?? ""
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> IgnoredApp? in
                guard let id = app.bundleIdentifier, !id.isEmpty, id != selfID,
                      !existing.contains(id) else { return nil }
                return IgnoredApp(bundleID: id, name: app.localizedName ?? id,
                                  skipAdaptiveCenter: true, skipReset: true)
            }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func columnWidth(_ feature: IgnoreFeature) -> CGFloat {
        feature == .adaptiveCenter ? 110 : 76
    }

    private func columnTitle(_ feature: IgnoreFeature) -> String {
        feature == .adaptiveCenter ? "自适应居中" : "复位"
    }

    var body: some View {
        HStack(spacing: 0) {
            Text("App").frame(width: 190, alignment: .leading)
            ForEach(features, id: \.self) { f in
                Text(columnTitle(f)).frame(width: columnWidth(f))
            }
            Spacer()
            Color.clear.frame(width: 24)
        }
        .font(.caption)
        .foregroundStyle(.secondary)

        ForEach(store.apps) { item in
            HStack(spacing: 0) {
                Text(item.name).lineLimit(1).truncationMode(.tail)
                    .frame(width: 190, alignment: .leading).help(item.bundleID)
                ForEach(features, id: \.self) { f in
                    Toggle("", isOn: binding(for: item, feature: f))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .frame(width: columnWidth(f))
                        .accessibilityLabel("\(item.name)：忽略\(columnTitle(f))")
                        .help("勾选后，\(columnTitle(f))对该 App 不生效")
                }
                Spacer()
                Button { store.remove(item.id) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless).frame(width: 24).help("从列表移除")
            }
        }

        Menu {
            if addCandidates.isEmpty {
                Text("当前没有可添加的运行中 App")
            } else {
                ForEach(addCandidates) { app in
                    Button(app.name) { store.add(app) }
                }
            }
            Divider()
            Button("从 .app 文件选择…") { addFromFile() }
        } label: {
            Label("添加 App", systemImage: "plus")
        }
        .help("从当前运行的 App 里选，或从磁盘选一个 .app；新加入的条目默认两项都勾选")
    }

    private func binding(for item: IgnoredApp, feature: IgnoreFeature) -> Binding<Bool> {
        Binding(
            get: {
                guard let cur = store.apps.first(where: { $0.bundleID == item.bundleID }) else { return false }
                return feature == .adaptiveCenter ? cur.skipAdaptiveCenter : cur.skipReset
            },
            set: { store.set(feature, value: $0, for: item.bundleID) }
        )
    }

    private func addFromFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择一个 App，把它加入忽略列表"
        panel.prompt = "添加"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? FileManager.default.displayName(atPath: url.path)
        store.add(IgnoredApp(bundleID: id, name: name, skipAdaptiveCenter: true, skipReset: true))
    }
}
