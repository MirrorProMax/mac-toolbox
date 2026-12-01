// swift-tools-version:5.9
//
// ⚠️ 当前环境(Swift 6.3 + CommandLineTools 14)下 `swift build` 走 SPM
// 链路会触发 PackageDescription 链接器 bug(ld 找不到 alloc_init 符号),
// 此 Package.swift 保留作开发约定参考,**实际编译走 ./build.sh**。
//
// import PackageDescription
//
// let package = Package(
//     name: "MacExitLock",
//     platforms: [.macOS(.v13)],
//     products: [
//         .executable(name: "MacExitLock", targets: ["MacExitLock"])
//     ],
//     targets: [
//         .executableTarget(
//             name: "MacExitLock",
//             path: "Sources/MacExitLock"
//         )
//     ]
// )