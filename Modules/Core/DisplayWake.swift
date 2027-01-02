import IOKit.pwr_mgt

/// #02-3 接入 Home Assistant：阻止 Mac 空闲睡眠断言。
/// HA 桥开着时挂 IOPM 断言，保证息屏期间 Mac 本体仍可执行命令。
enum DisplayWake {
    private static var assertionID: IOPMAssertionID = 0

    /// 开 / 关「阻止 Mac 空闲睡眠」断言。重复调用幂等。
    static func setPreventSleep(_ on: Bool) {
        if on {
            guard assertionID == 0 else { return }
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Mac 工具箱 #02-3 接入 Home Assistant" as CFString,
                &id)
            if result == kIOReturnSuccess { assertionID = id }
        } else {
            guard assertionID != 0 else { return }
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
    }
}
