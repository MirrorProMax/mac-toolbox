import AppKit
import SwiftUI

/// #02 显示器管理：合并原「亮度控制」(#03)、「音量控制」(#04)、「接入 Home Assistant」(#05)。
/// 能力：菜单 + 设置 + 生命周期。
/// 子功能编号只在源码 / 文档里区分：#02-1 亮度控制、#02-2 音量控制、
/// #02-3 接入 Home Assistant、#02-4 解锁自动 Sidecar；
/// UI 不显示子编号。
/// （2026-12-07 重排与裁剪：页签连续编号，原 #02-4/#02-5（HA/Sidecar）顺次前移为 #02-3/#02-4；
/// HomePod 自动切回功能已整体移除，连同 Core 的 AudioMonitor。）
final class DisplayManagementModule: ToolboxModule {
    let code = "02"
    let name = "显示器管理"
    let symbolName = "display"
    let summary = "外接显示器亮度、音量与静音、接入 Home Assistant。"
    let capabilities: ModuleCapabilities = [.menu, .settings, .lifecycle]

    lazy var menuSpec: MenuSpec? = MenuSpec { [weak self] in
        guard let self else { return [] }
        let svc = MediaLevelService.shared
        var items: [NSMenuItem] = [.info("亮度控制")]
        if let target = svc.targetDisplay() {
            items.append(.info("目标显示器：\(DisplayResolver.name(for: target.id))（光标）"))
        }
        items.append(.info(svc.brightnessSummary()))
        if svc.brightnessOn {
            items.append(.action("调亮", target: svc, action: #selector(MediaLevelService.brightnessUp)))
            items.append(.action("调暗", target: svc, action: #selector(MediaLevelService.brightnessDown)))
        } else {
            items.append(.info("已关闭"))
        }

        items.append(.separator())
        items.append(.info("音量控制"))
        items.append(.info("当前输出：\(svc.currentOutputName)"))
        items.append(.info(svc.volumeSummary()))
        if svc.volumeOn {
            items.append(.action("调高", target: svc, action: #selector(MediaLevelService.volumeUp)))
            items.append(.action("调低", target: svc, action: #selector(MediaLevelService.volumeDown)))
            items.append(.action("静音 / 恢复", target: svc, action: #selector(MediaLevelService.toggleMute)))
        } else {
            items.append(.info("已关闭"))
        }

        items.append(.separator())
        items.append(.info("接入 Home Assistant"))
        items.append(.info(HADisplayBridge.shared.stateText))
        if Preferences.haEnabled {
            items.append(.action("立即唤醒显示器", target: self, action: #selector(wake)))
            items.append(.action("让显示器息屏", target: self, action: #selector(sleep)))
        } else {
            items.append(.info("已关闭"))
        }

        items.append(.separator())
        items.append(.info("Sidecar"))
        if Preferences.sidecarAutoConnectEnabled {
            items.append(.info(SidecarAutoConnect.isConnected ? "iPad 已连接" : "解锁且无外接屏时自动连"))
        } else {
            items.append(.info("已关闭"))
        }
        return items
    }

    let settingsSpec: SettingsSpec? = SettingsSpec { AnyView(DisplayManagementSettings()) }

    /// 两条媒体通道一次登记即可（服务内部按开关取交集）；HA 桥与 Sidecar 自动连独立启停。
    let lifecycleSpec: LifecycleSpec? = LifecycleSpec(
        start: {
            MediaLevelService.shared.start(brightnessAvailable: true, volumeAvailable: true)
            HADisplayBridge.shared.start()
            SidecarAutoConnect.shared.start()
        },
        stop: {
            SidecarAutoConnect.shared.stop()
            HADisplayBridge.shared.stop()
            MediaLevelService.shared.stop()
        }
    )

    @objc private func wake() { HADisplayBridge.shared.wakeNow() }
    @objc private func sleep() { HADisplayBridge.shared.sleepNow() }
}

/// 设置面板保留为标签页；选中页签持久化（重开恢复上次停留页，2026-12-07 用户要求）。
private struct DisplayManagementSettings: View {
    @AppStorage("settingsTab.02") private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            BrightnessSettings()
                .padding(.top, 24)
                .tabItem { Label("1. 亮度", systemImage: "sun.max") }.tag(0)
            VolumeSettings()
                .padding(.top, 24)
                .tabItem { Label("2. 音量", systemImage: "speaker.wave.2") }.tag(1)
            HADisplaySettings()
                .padding(.top, 24)
                .tabItem { Label("3. 接入 Home Assistant", systemImage: "house") }.tag(2)
            SidecarAutoConnectSettings()
                .padding(.top, 24)
                .tabItem { Label("4. Sidecar", systemImage: "ipad.and.arrow.forward") }.tag(3)
        }
        // 贴合详情区可用高度，不设 minHeight：早先的 minHeight:560 会把整个设置窗口
        // 根视图撑到超过窗口默认高度，内容向上溢出，顶部大标题（#02 显示器管理）被
        // titlebar 裁掉（2026-12-07 用户实录）。改 maxHeight:.infinity 让 TabView 吃掉
        // VStack 剩余空间即可，切换页签也不跳高。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
