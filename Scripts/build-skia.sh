#!/bin/sh
# Builds the Skia that AtomicGraphics draws with on the GPU of the Mac: chrome/m160, with Metal and CoreText and none
# of its other libraries. It goes next to the repositories, in ../Skia, or where ATOMIC_SKIA_PATH says; AtomicGraphics
# finds it there and, without it, draws with CoreGraphics as before.
#
#   Scripts/build-skia.sh            # clones Skia (some 320 MB) if it is not there yet, then builds it
#
# It needs git, python3 and ninja.
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
skia=${ATOMIC_SKIA_PATH:-$(dirname "$here")/Skia}
branch=chrome/m160

if [ ! -d "$skia/.git" ]; then
    git clone --branch "$branch" --depth 1 https://skia.googlesource.com/skia "$skia"
fi
cd "$skia"
[ -x bin/gn ] || python3 bin/fetch-gn

bin/gn gen out/Metal --args='
is_official_build = true
is_debug = false
target_cpu = "arm64"
skia_use_partition_alloc = false
skia_use_metal = true
skia_enable_ganesh = true
skia_enable_graphite = false
skia_enable_pdf = false
skia_use_expat = false
skia_use_icu = false
skia_use_harfbuzz = false
skia_use_libjpeg_turbo_decode = false
skia_use_libjpeg_turbo_encode = false
skia_use_libpng_decode = false
skia_use_libpng_encode = false
skia_use_libwebp_decode = false
skia_use_libwebp_encode = false
skia_use_zlib = false
skia_use_wuffs = false
skia_enable_skottie = false
skia_enable_svg = false
skia_use_fontconfig = false
skia_use_freetype = false
skia_use_dng_sdk = false
skia_use_piex = false
skia_use_xps = false
skia_enable_skshaper = false
skia_enable_skparagraph = false
skia_enable_tools = false
skia_use_gl = false
skia_use_vulkan = false
skia_use_dawn = false
'
ninja -C out/Metal skia
echo "Skia: $skia/out/Metal/libskia.a"
