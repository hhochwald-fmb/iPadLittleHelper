// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "iPadLittleHelper",
    defaultLocalization: "de",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "iPadLittleHelper",
            path: "Sources/iPadLittleHelper"
        ),
        .testTarget(
            name: "iPadLittleHelperTests",
            dependencies: ["iPadLittleHelper"],
            path: "Tests/iPadLittleHelperTests"
        )
    ]
)
