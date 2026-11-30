// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "desk-control",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "deskprobe",
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                "-Xlinker", "__info_plist", "-Xlinker", "Sources/deskprobe/Info.plist",
            ])]
        ),
        .target(name: "DeskCore"),
        .executableTarget(
            name: "DeskControl",
            dependencies: ["DeskCore"],
            exclude: ["Info.plist"]
        ),
        .executableTarget(
            name: "desk-e2e",
            dependencies: ["DeskCore"],
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                "-Xlinker", "__info_plist", "-Xlinker", "Sources/desk-e2e/Info.plist",
            ])]
        ),
        .testTarget(name: "DeskCoreTests", dependencies: ["DeskCore"]),
    ]
)
