// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CmdCCTranslate",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "CmdCCTranslate", path: "Sources")
    ]
)
