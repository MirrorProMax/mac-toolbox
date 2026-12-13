import Foundation

/// 屏幕 OSD 互斥协调器：同一时间只允许音量或亮度其中一个浮层在屏。
/// 两个 OSD 的 show 都在主线程调用，后触发的一方立刻收起另一方（后来者胜）。
/// 这样同时调音量 + 亮度时，不会出现两个胶囊叠在一起互相遮挡。
enum OSDKind {
    case volume
    case brightness
}

final class OSDCoordinator {
    static let shared = OSDCoordinator()

    private var current: OSDKind?

    private init() {}

    /// 由 VolumeOSD / BrightnessOSD 在 main 队列的 show 开头调用。
    func claim(_ kind: OSDKind) {
        guard current != kind else { return }
        current = kind
        switch kind {
        case .volume:
            BrightnessOSD.shared.dismiss()
        case .brightness:
            VolumeOSD.shared.dismiss()
        }
    }

    /// 浮层自然淡出后调用；只有当前拥有者才能清空标记，避免旧浮层关掉新浮层的状态。
    func release(_ kind: OSDKind) {
        guard current == kind else { return }
        current = nil
    }
}
