// swift-tools-version: 6.0
import PackageDescription

// Direct2D is only on Windows, where it does what CoreGraphics does on the Mac.
#if os(Windows)
let platformTargets: [Target] = [
    .target(
        name: "CDirect2DCanvas",
        cxxSettings: [.unsafeFlags(["-O2", "-std=c++17"])],
        linkerSettings: ["d2d1", "d3d11", "dxgi", "dxguid", "dwrite", "ole32", "windowscodecs"].map { .linkedLibrary($0) }
    ),
]
let platformDependencies: [Target.Dependency] = ["CDirect2DCanvas"]
#else
let platformTargets: [Target] = []
let platformDependencies: [Target.Dependency] = []
#endif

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
                .linkedLibrary("d3d11", .when(platforms: [.windows])),
                .linkedLibrary("dxgi", .when(platforms: [.windows])),
                .linkedLibrary("dcomp", .when(platforms: [.windows])),
                .linkedLibrary("dwrite", .when(platforms: [.windows])),
                .linkedLibrary("dxguid", .when(platforms: [.windows])),
                .linkedLibrary("ole32", .when(platforms: [.windows])),
                .linkedLibrary("user32", .when(platforms: [.windows])),
                .linkedLibrary("gdi32", .when(platforms: [.windows]))
            ]
        ),
        .target(
            name: "AtomicGraphics",
            dependencies: ["CDirect2D"] + platformDependencies,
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
    ] + platformTargets
)
