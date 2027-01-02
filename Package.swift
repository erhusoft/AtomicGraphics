// swift-tools-version: 6.0
import PackageDescription

// Direct2D is only on Windows, where it does what CoreGraphics does on the Mac.
// Optional Skia (Direct3D 12 + Ganesh) is enabled on Windows when `skia.lib` is built at
// `ATOMIC_SKIA_PATH/out/D3D12-<arch>/skia.lib` (or `../Skia/out/D3D12-<arch>/skia.lib`).
// Without it, CSkia compiles empty stubs (`skb_available() == 0`) and Direct2D stays unchanged.
#if os(Windows)
import Foundation
#if arch(arm64)
let winSkiaOut = "out/D3D12-arm64"
#else
let winSkiaOut = "out/D3D12-x64"
#endif
let skia = ProcessInfo.processInfo.environment["ATOMIC_SKIA_PATH"]
    ?? URL(fileURLWithPath: Context.packageDirectory).deletingLastPathComponent().appendingPathComponent("Skia").path
let winSkiaLibDir = skia + "/" + winSkiaOut
let hasSkia = FileManager.default.fileExists(atPath: winSkiaLibDir + "/skia.lib")
let platformTargets: [Target] = [
    .target(
        name: "CDirect2DCanvas",
        cxxSettings: [.unsafeFlags(["-O2", "-std=c++17"])],
        linkerSettings: ["d2d1", "d3d11", "dxgi", "dxguid", "dwrite", "ole32", "windowscodecs"].map { .linkedLibrary($0) }
    ),
    .target(
        name: "CSkia",
        exclude: ["CSkia_mac.mm"],
        cxxSettings: hasSkia
            ? [.unsafeFlags(["-I", skia, "-std=c++20", "-DSK_DIRECT3D", "-DSK_GANESH", "-DNOMINMAX", "-DWIN32_LEAN_AND_MEAN"])]
            : [],
        linkerSettings: hasSkia
            ? [.unsafeFlags(["-L", winSkiaLibDir, "-lskia"])]
                + ["d3d12", "dxgi", "d3dcompiler", "dwrite", "gdi32", "user32", "ole32", "oleaut32", "usp10", "fontsub", "uuid"].map { .linkedLibrary($0) }
            : []
    ),
    .testTarget(name: "CSkiaTests", dependencies: ["CSkia", "AtomicGraphics"]),
]
let platformDependencies: [Target.Dependency] = ["CDirect2DCanvas"]
let platformProducts: [Product] = [.library(name: "CSkia", targets: ["CSkia"])]
#elseif os(macOS)
// Skia draws on the GPU of the Mac once it is built next to the repositories (Scripts/build-skia.sh), or where
// ATOMIC_SKIA_PATH says. Without it CSkia is there but draws nothing, and CoreGraphics draws everything.
import Foundation
let skia = ProcessInfo.processInfo.environment["ATOMIC_SKIA_PATH"]
    ?? URL(fileURLWithPath: Context.packageDirectory).deletingLastPathComponent().appendingPathComponent("Skia").path
let hasSkia = FileManager.default.fileExists(atPath: skia + "/out/Metal/libskia.a")
let platformTargets: [Target] = [
    .target(
        name: "CSkia",
        exclude: ["CSkia_win.cpp"],
        cxxSettings: hasSkia ? [.unsafeFlags(["-I", skia, "-std=c++20", "-DSK_METAL", "-DSK_GANESH", "-fobjc-arc"])]
            : [],
        linkerSettings: (hasSkia ? [.unsafeFlags(["-L", skia + "/out/Metal", "-lskia"])] : [])
            + ["Metal", "CoreText", "CoreGraphics", "CoreFoundation", "Foundation", "QuartzCore"].map { .linkedFramework($0) }
    ),
    .testTarget(name: "CSkiaTests", dependencies: ["CSkia", "AtomicGraphics"]),
]
let platformDependencies: [Target.Dependency] = []
let platformProducts: [Product] = [.library(name: "CSkia", targets: ["CSkia"])]
#else
let platformTargets: [Target] = []
let platformDependencies: [Target.Dependency] = []
let platformProducts: [Product] = []
#endif

let package = Package(
    name: "AtomicGraphics",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AtomicGraphics", targets: ["AtomicGraphics"]),
        .library(name: "AtomicGraphicsCompatibility", targets: ["AtomicGraphicsCompatibility"]),
        .library(name: "CDirect2D", targets: ["CDirect2D"]),
    ] + platformProducts,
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
                .linkedLibrary("gdi32", .when(platforms: [.windows])),
                .linkedLibrary("windowscodecs", .when(platforms: [.windows]))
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
