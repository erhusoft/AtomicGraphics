// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WinCoreGraphics",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "WinCoreGraphics", targets: ["WinCoreGraphics"]),
    ],
    targets: [
        .target(
            name: "WinCoreGraphics",
            dependencies: []
        ),
        .testTarget(
            name: "WinCoreGraphicsTests",
            dependencies: ["WinCoreGraphics"]
        ),
    ]
)
