<#
.SYNOPSIS
Builds Skia (chrome/m160) as a static library (`skia.lib`) for Windows (ARM64 or x64) using
Ganesh + Direct3D 12 + DirectWrite, compiled with Swift's `clang-cl` and `/MD` dynamic CRT.

.DESCRIPTION
Only fetches the two external dependencies required by the Direct3D 12 backend at the exact
commits pinned by Skia chrome/m160 DEPS:
  - third_party/externals/d3d12allocator @ 169895d529dfce00390a20e69c2f516066fe7a3b
  - third_party/externals/spirv-cross    @ b8fcf307f1f347089e3c46eb4451d27f32ebc8d3

Requires git, ninja, Visual Studio (MSVC + Windows 10/11 SDK), Swift toolchain clang-cl, and gn.exe
(placed in $SkiaDir\bin\gn.exe or on PATH). AtomicGraphics finds the built library automatically
when ATOMIC_SKIA_PATH points to $SkiaDir (or when built in ..\Skia next to the repositories).
#>
param(
    [string]$SkiaDir = $(if ($env:ATOMIC_SKIA_PATH) { $env:ATOMIC_SKIA_PATH } else { Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) "Skia" }),
    [ValidateSet("arm64", "x64")]
    [string]$Arch = $(if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }),
    [string]$ClangWin = "",
    [string]$WinVC = "",
    [string]$WinSDK = "C:/Program Files (x86)/Windows Kits/10",
    [string]$NinjaPath = ""
)

$ErrorActionPreference = "Stop"

# 1. Fetch pinned D3D12 external dependencies (only d3d12allocator and spirv-cross).
$extDir = Join-Path $SkiaDir "third_party\externals"
New-Item -ItemType Directory -Force -Path $extDir | Out-Null

function Ensure-PinnedRepo([string]$Name, [string]$Url, [string]$Commit) {
    $dir = Join-Path $extDir $Name
    if (Test-Path (Join-Path $dir ".git")) {
        $head = (git -C $dir rev-parse HEAD 2>$null)
        if ($head -eq $Commit) { return }
    }
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    git init $dir | Out-Null
    git -C $dir remote add origin $Url
    git -C $dir fetch --depth 1 origin $Commit
    git -C $dir checkout FETCH_HEAD | Out-Null
}

Ensure-PinnedRepo "d3d12allocator" "https://skia.googlesource.com/external/github.com/GPUOpen-LibrariesAndSDKs/D3D12MemoryAllocator.git" "169895d529dfce00390a20e69c2f516066fe7a3b"
Ensure-PinnedRepo "spirv-cross" "https://chromium.googlesource.com/external/github.com/KhronosGroup/SPIRV-Cross" "b8fcf307f1f347089e3c46eb4451d27f32ebc8d3"

# 2. Discover Swift clang-cl, Visual Studio VC, and Ninja.
if (-not $ClangWin) {
    $clangCl = Get-Command clang-cl.exe -ErrorAction SilentlyContinue
    if ($clangCl) {
        $ClangWin = (Split-Path -Parent (Split-Path -Parent $clangCl.Source)) -replace '\\', '/'
    } else {
        $swiftRoot = Join-Path $env:LOCALAPPDATA "Programs\Swift\Toolchains"
        $found = Get-ChildItem -Path $swiftRoot -Filter clang-cl.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $found) { throw "Could not find clang-cl.exe. Pass -ClangWin <path-to-usr>." }
        $ClangWin = (Split-Path -Parent (Split-Path -Parent $found.FullName)) -replace '\\', '/'
    }
}

if (-not $WinVC) {
    foreach ($ver in @("18", "2022", "2019")) {
        foreach ($ed in @("Community", "Professional", "Enterprise", "BuildTools")) {
            $cand = "C:\Program Files\Microsoft Visual Studio\$ver\$ed\VC"
            if (Test-Path $cand) { $WinVC = ($cand -replace '\\', '/'); break }
        }
        if ($WinVC) { break }
    }
    if (-not $WinVC) { throw "Could not find Visual Studio VC directory. Pass -WinVC <path>." }
}

if (-not $NinjaPath) {
    $n = Get-Command ninja.exe -ErrorAction SilentlyContinue
    if ($n) {
        $NinjaPath = $n.Source
    } else {
        $vsRoot = Split-Path -Parent $WinVC
        $cand = Join-Path ($vsRoot -replace '/', '\') "Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe"
        if (Test-Path $cand) { $NinjaPath = $cand }
        else { throw "Could not find ninja.exe. Pass -NinjaPath <path>." }
    }
}

$outRel = "out/D3D12-$Arch"
$outDir = Join-Path $SkiaDir ($outRel -replace '/', '\')

# 3. Run gn gen if build.ninja is not already present in $outDir.
if (-not (Test-Path (Join-Path $outDir "build.ninja"))) {
    $gnExe = Join-Path $SkiaDir "bin\gn.exe"
    if (-not (Test-Path $gnExe)) {
        $gnCmd = Get-Command gn.exe -ErrorAction SilentlyContinue
        if ($gnCmd) { $gnExe = $gnCmd.Source }
        else { throw "gn.exe not found at $gnExe or on PATH." }
    }
    $gnArgs = @(
        "is_official_build = true",
        "is_debug = false",
        "target_os = `"win`"",
        "target_cpu = `"$Arch`"",
        "win_vc = `"$WinVC`"",
        "win_sdk = `"$WinSDK`"",
        "clang_win = `"$ClangWin`"",
        "skia_use_partition_alloc = false",
        "skia_use_direct3d = true",
        "skia_enable_ganesh = true",
        "skia_enable_graphite = false",
        "skia_use_gl = false",
        "skia_use_vulkan = false",
        "skia_use_dawn = false",
        "skia_use_metal = false",
        "skia_enable_pdf = false",
        "skia_use_expat = false",
        "skia_use_icu = false",
        "skia_use_harfbuzz = false",
        "skia_use_libjpeg_turbo_decode = false",
        "skia_use_libjpeg_turbo_encode = false",
        "skia_use_libpng_decode = false",
        "skia_use_libpng_encode = false",
        "skia_use_libwebp_decode = false",
        "skia_use_libwebp_encode = false",
        "skia_use_zlib = false",
        "skia_use_wuffs = false",
        "skia_enable_skottie = false",
        "skia_enable_svg = false",
        "skia_use_fontconfig = false",
        "skia_use_freetype = false",
        "skia_use_dng_sdk = false",
        "skia_use_piex = false",
        "skia_use_xps = false",
        "skia_enable_skshaper = false",
        "skia_enable_skparagraph = false",
        "skia_enable_tools = false",
        "extra_cflags = [`"/MD`"]"
    ) -join "`n"

    Push-Location $SkiaDir
    try {
        & $gnExe gen $outRel --args="$gnArgs"
        if ($LASTEXITCODE -ne 0) { throw "gn gen failed ($LASTEXITCODE)" }
    } finally {
        Pop-Location
    }
}

# 4. Build skia.lib.
& $NinjaPath -C $outDir skia
if ($LASTEXITCODE -ne 0) { throw "ninja failed ($LASTEXITCODE)" }
Write-Host "Skia: $(Join-Path $outDir 'skia.lib')"
