// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Claudio",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Claudio",
            path: "Claudio",
            exclude: ["Info.plist"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "ClaudioTests",
            dependencies: ["Claudio"],
            path: "Tests/ClaudioTests"
        )
    ]
)
