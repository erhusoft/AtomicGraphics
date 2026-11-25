// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WinCoreGraphics",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "WinCoreGraphics", targets: ["WinCoreGraphics"]),
        .library(name: "CDirect2D", targets: ["CDirect2D"]),
    ],
    targets: [
        .target(
            name: "CDirect2D",
            dependencies: [],
            path: "Sources/CDirect2D",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("include"),
                .headerSearchPath("internal")
            ],
            linkerSettings: [
                .linkedLibrary("d2d1", .when(platforms: [.windows])),
                .linkedLibrary("dwrite", .when(platforms: [.windows])),
                .linkedLibrary("dxguid", .when(platforms: [.windows])),
                .linkedLibrary("ole32", .when(platforms: [.windows]))
            ]
        ),
        .target(
            name: "WinCoreGraphics",
            dependencies: ["CDirect2D"],
            swiftSettings: [
                .define("STANDALONE"),
                // The software rasterizer is pixel-bound: keep it optimized even in debug builds.
                .unsafeFlags(["-O"], .when(platforms: [.macOS], configuration: .debug))
            ]
        ),
        .testTarget(
            name: "WinCoreGraphicsTests",
            dependencies: ["WinCoreGraphics"]
        ),
        .testTarget(
            name: "WinCoreGraphicsNativeMacTests",
            dependencies: ["WinCoreGraphics"],
            path: "Tests/WinCoreGraphicsNativeMacTests"
        ),
    ]
)
