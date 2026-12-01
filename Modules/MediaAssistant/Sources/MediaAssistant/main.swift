import AppKit
import Foundation
import CoreGraphics

private func firstDisplay() -> DisplayDevice? {
    DDCController.shared.externalDisplays().first
}

// --set-lum N / --set-vol N：设置亮度/音量并回读，验证 DDC 写闭环。
for (flag, channel) in [("--set-lum", "luminance"), ("--set-vol", "volume")] {
    if let idx = CommandLine.arguments.firstIndex(of: flag),
       idx + 1 < CommandLine.arguments.count,
       let target = Int(CommandLine.arguments[idx + 1]) {
        guard let display = firstDisplay() else {
            print("\(flag)=false error=noDDCDisplay")
            exit(1)
        }
        let result = channel == "luminance"
            ? DDCController.shared.setLuminance(target, on: display.id)
            : DDCController.shared.setVolume(target, on: display.id)
        switch result {
        case .success(let v): print("\(flag)=\(v.current) max=\(v.max) display=\(display.id)")
        case .failure(let e): print("\(flag)=false error=\(e.localizedDescription)")
        }
        exit(0)
    }
}

// --step ±1 / --vol-step ±1：模拟一次按键，验证 16 档映射与 OSD。
for (flag, levelController) in [("--step", NativeLevel.brightness), ("--vol-step", NativeLevel.volume)] {
    if let idx = CommandLine.arguments.firstIndex(of: flag),
       idx + 1 < CommandLine.arguments.count,
       let delta = Int(CommandLine.arguments[idx + 1]) {
        guard let display = firstDisplay() else {
            print("\(flag)=false error=noDDCDisplay")
            exit(1)
        }
        levelController.syncFromDisplay(display)
        let level = levelController.step(delta, on: display)
        usleep(150_000)
        let code: UInt8 = levelController === NativeLevel.brightness ? VCPCode.luminance : VCPCode.volume
        switch DDCController.shared.readVCP(code, on: display.id) {
        case .success(let v):
            print("\(flag) level=\(level)/16 ddc=\(v.current)/\(v.max) target=\(type(of: levelController).ddcValue(for: level, max: v.max))")
        case .failure(let e):
            print("\(flag) level=\(level)/16 ddc=error error=\(e.localizedDescription)")
        }
        exit(0)
    }
}

// --gate-test：验证「音频输出是否显示器」判定（纯逻辑，不改系统音频设置）。
if CommandLine.arguments.contains("--gate-test") {
    guard let display = firstDisplay() else {
        print("gate-test=false error=noDDCDisplay")
        exit(1)
    }
    let output = DisplayAudioGate.currentOutput()
    let model = CGDisplayModelNumber(display.id)
    print("output=\(output.name) uid=\(output.uid)")
    print(String(format: "display=%d vendor=0x%04X model=0x%04X", display.id, display.vendor, model))
    print("current=\(DisplayAudioGate.matches(uid: output.uid, name: output.name, display: display))")
    print("fakeSpeaker=\(DisplayAudioGate.matches(uid: "BuiltInSpeakerDevice", name: "MacBook Air 扬声器", display: display))")
    print("otherDisplay=\(DisplayAudioGate.matches(uid: "05AC1234-0000-0000-0000-000000000000", name: "Other Monitor", display: display))")
    exit(0)
}

// --selfcheck：只跑 DDC/OSD 自检并退出，不接管菜单栏与按键。
if CommandLine.arguments.contains("--selfcheck") {
    var lines: [String] = []
    lines.append("app=媒体助手 v1.0.0 (Swift)")
    let displays = DDCController.shared.externalDisplays()
    lines.append("displays=\(displays.count)")
    for d in displays {
        lines.append("display=\(d.id) vendor=\(d.vendor) serial=\(d.serial) key=\(d.stableKey)")
        switch DDCController.shared.getLuminance(on: d.id) {
        case .success(let v): lines.append("  lum=\(v.current)/\(v.max)")
        case .failure(let e): lines.append("  lum=error \(e.localizedDescription)")
        }
        switch DDCController.shared.getVolume(on: d.id) {
        case .success(let v): lines.append("  vol=\(v.current)/\(v.max)")
        case .failure(let e): lines.append("  vol=error \(e.localizedDescription)")
        }
    }
    OSDController.showBrightness(value: 8, total: 16)
    lines.append("osd=true")
    let audioOutput = DisplayAudioGate.currentOutput()
    lines.append("output=\(audioOutput.name) uid=\(audioOutput.uid)")
    for d in displays {
        lines.append("  volumeGate=\(DisplayAudioGate.isDisplayOutput(d)) for=\(d.id)")
    }
    lines.append("accessibility=\(AXIsProcessTrusted())")
    let text = lines.joined(separator: "\n") + "\n"
    try? text.write(toFile: "/tmp/media_assistant_swift_selfcheck.txt", atomically: true, encoding: .utf8)
    print(text)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
