#!/bin/bash
# FFmpeg with nothing in it but its H.265 decoder, for the Windows app: libwebrtc loads avcodec-62.dll and avutil-60.dll
# on computers without Windows' own decoder (native/libwebrtc/src/wmf_h265_decoder.cc). FFmpeg's ready-made DLLs hold
# every format it knows (93 MB); these two are 3.4 MB. Runs on Linux (.github/workflows/ffmpeg.yml):
#
#   sudo apt-get install -y gcc-mingw-w64-x86-64-posix nasm
#   native/ffmpeg/build.sh <folder for the result>
#
# FFmpeg fixes its decoders now and then, and this one reads what other people send: when a new 8.1.x comes out,
# change the version and hash here, the release tag in ffmpeg.yml, and the tag and hash in .github/add-ffmpeg.ps1.
# Another branch than 8.1 can have other DLL names: the decoder knows avcodec-60 to 62.
set -euo pipefail
version=8.1.4
sha256=8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac # signed by FFmpeg's release key, checked 2026-12-23
out=$(mkdir -p "$1" && cd "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

source_file=$out/ffmpeg-$version.tar.xz
[ -f "$source_file" ] || curl -fsSL --retry 5 --retry-all-errors -o "$source_file" "https://ffmpeg.org/releases/ffmpeg-$version.tar.xz"
echo "$sha256  $source_file" | sha256sum -c -
mkdir "$work/source" "$work/build"
tar xf "$source_file" -C "$work/source" --strip-components=1

cd "$work/build"
# -static: the DLLs need nothing but Windows and each other (the app folder has no mingw libraries).
options=(
  --arch=x86_64 --target-os=mingw32 --enable-cross-compile --cross-prefix=x86_64-w64-mingw32-
  --cc=x86_64-w64-mingw32-gcc-posix --enable-shared --disable-static --disable-everything --disable-autodetect
  --disable-programs --disable-doc --disable-network --disable-debug --disable-avdevice --disable-avformat
  --disable-avfilter --disable-swscale --disable-swresample --enable-w32threads --enable-x86asm
  --enable-decoder=hevc "--extra-ldflags=-static -static-libgcc -Wl,--no-insert-timestamp"
)
"$work/source/configure" --prefix=/ "${options[@]}" >configure.log || { tail -30 configure.log; exit 1; }
# Without threads or the assembly it would still build, and be far too slow for a 1440p screen.
for needed in HAVE_W32THREADS HAVE_X86ASM HAVE_AVX2_EXTERNAL; do
  grep -q "^#define $needed 1$" config.h || { echo "FFmpeg was configured without $needed"; exit 1; }
done
grep -q '^#define CONFIG_HEVC_DECODER 1$' config_components.h
grep -qE '^#define CONFIG_(GPL|NONFREE|VERSION3) 1$' config.h && { echo 'Not an LGPL build'; exit 1; }
make -j"$(nproc)" >make.log 2>&1 || { tail -30 make.log; exit 1; }
x86_64-w64-mingw32-strip --strip-unneeded libavcodec/avcodec-62.dll libavutil/avutil-60.dll
cp libavcodec/avcodec-62.dll libavutil/avutil-60.dll "$out/"
cp "$work/source/COPYING.LGPLv2.1" "$out/FFMPEG-LICENSE.txt"
{
  echo
  echo "avcodec-62.dll and avutil-60.dll are FFmpeg $version (https://ffmpeg.org), built with only its H.265 decoder:"
  echo "configure ${options[*]}"
  echo "The source is next to these files in Destinova's release for them, and at"
  echo "https://ffmpeg.org/releases/ffmpeg-$version.tar.xz"
} >>"$out/FFMPEG-LICENSE.txt"

for dll in "$out"/*.dll; do
  other=$(x86_64-w64-mingw32-objdump -p "$dll" | sed -n 's/.*DLL Name: //p' | grep -viE '^(kernel32|msvcrt|bcrypt|user32|advapi32|avutil-60)\.dll$' || true)
  [ -z "$other" ] || { echo "$(basename "$dll") needs $other"; exit 1; }
done
ls -l "$out"
