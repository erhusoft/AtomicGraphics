// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CoreGraphics",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "CoreGraphics", targets: ["CoreGraphics"]),
    ],
    targets: [
        .target(
            name: "CoreGraphics",
            dependencies: []
        ),
        .testTarget(
            name: "CoreGraphicsTests",
            dependencies: ["CoreGraphics"]
        ),
    ]
)
