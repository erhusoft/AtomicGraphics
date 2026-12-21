// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AtomicGraphics",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AtomicGraphics", targets: ["AtomicGraphics"]),
        .library(name: "AtomicGraphicsCompatibility", targets: ["AtomicGraphicsCompatibility"]),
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
            name: "AtomicGraphics",
            dependencies: ["CDirect2D"],
            swiftSettings: [
                .define("STANDALONE"),
                // The software rasterizer is pixel-bound: keep it optimized even in debug builds.
                .unsafeFlags(["-O"], .when(platforms: [.macOS], configuration: .debug))
            ]
        ),
        .target(
            name: "AtomicGraphicsCompatibility",
            dependencies: ["AtomicGraphics"]
        ),
        .testTarget(
            name: "AtomicGraphicsTests",
            dependencies: ["AtomicGraphics"]
        ),
        .testTarget(
            name: "AtomicGraphicsNativeMacTests",
            dependencies: ["AtomicGraphics"],
            path: "Tests/AtomicGraphicsNativeMacTests"
        ),
    ]
)
