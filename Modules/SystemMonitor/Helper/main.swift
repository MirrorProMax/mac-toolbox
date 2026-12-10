import AppKit

// 四个 helper 共用这份二进制，靠 bundle ID 尾缀区分画哪一个圆环。
// bundle ID 形如 com.example.mactoolbox.status.cpu。
let identifier = Bundle.main.bundleIdentifier ?? ""
let raw = identifier.components(separatedBy: ".").last ?? "cpu"
let kind = IndicatorKind(rawValue: raw) ?? .cpu

let app = NSApplication.shared
let delegate = StatusHelperDelegate(kind: kind)
app.delegate = delegate
app.setActivationPolicy(.accessory) // 无 Dock 图标，只有菜单栏圆环
app.run()
