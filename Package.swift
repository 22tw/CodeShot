// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CodeShot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "CodeShot",
            path: "Sources/CodeShot",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("AVKit"),
            ]
        )
    ]
)
