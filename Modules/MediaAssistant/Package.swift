// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MediaAssistant",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MediaAssistant", targets: ["MediaAssistant"])
    ],
    targets: [
        .executableTarget(
            name: "MediaAssistant",
            dependencies: [],
            path: "Sources/MediaAssistant",
            exclude: ["OSD.framework", "Bridging-Header.h"]
        ),
    ]
)
