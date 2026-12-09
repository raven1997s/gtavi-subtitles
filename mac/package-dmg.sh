#!/bin/sh
# Build on Apple Silicon or Intel with Xcode CLI tools, CMake, and uv installed.
set -eu
mac=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
out=$mac/../dist
arch=$(uname -m)
export MACOSX_DEPLOYMENT_TARGET=13.0
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/image/GameSub LAN.app"
res="$app/Contents/Resources"
media=${GAMESUB_MEDIA_CACHE:-"$HOME/Library/Caches/gamesub-media/ff8.0.1-whisper1.9.6-$arch"}
mkdir -p "$app/Contents/MacOS" "$res/bin" "$res/build" "$res/licenses" "$out"
"$mac/gui/build-media.sh" "$media"
cmake -S "$mac" -B "$stage/native" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DBUILD_TESTING=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build "$stage/native" --target recognize --parallel
cp "$stage/native/recognize" "$res/build/"
cp "$media/ffmpeg" "$media/whisper-cli" "$res/bin/"
xcrun swiftc -target "$arch-apple-macos13.0" -parse-as-library -O "$mac/AppAudio.swift" -o "$res/build/AppAudio"
xcrun swiftc -target "$arch-apple-macos13.0" -parse-as-library -O "$mac/gui/Console.swift" -o "$app/Contents/MacOS/SubtitleHost"
cp "$mac/gui/Info.plist" "$app/Contents/"
icon="$stage/Radio.iconset"
mkdir "$icon"
for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$mac/web/icon-512.png" --out "$icon/icon_${sz}x${sz}.png" >/dev/null
    sips -z "$((sz * 2))" "$((sz * 2))" "$mac/web/icon-512.png" --out "$icon/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$icon" -o "$res/Radio.icns"
cp "$mac/server.py" "$mac/install_packs.py" "$mac/asr.py" "$mac/browser_input.py" "$mac/gui/setup.py" "$res/"
cp -R "$mac/web" "$mac/input" "$res/"
# The standalone distribution uses loader-relative libpython. No host interpreter at runtime.
uv python install 3.13.11
runtime="$(uv python find --managed-python 3.13.11)"
pfx="$("$runtime" -I -c 'import sys;print(sys.base_prefix)')"
mkdir -p "$res/python/bin" "$res/python/lib"
cp -L "$runtime" "$res/python/bin/python3"
cp -L "$pfx/lib/libpython3.13.dylib" "$res/python/lib/"
install_name_tool -id @rpath/libpython3.13.dylib "$res/python/lib/libpython3.13.dylib"
codesign --force --sign - "$res/python/lib/libpython3.13.dylib"
rsync -a --exclude '__pycache__' --exclude 'site-packages' --exclude 'ensurepip' --exclude 'tkinter' --exclude '_tkinter*.so' "$pfx/lib/python3.13/" "$res/python/lib/python3.13/"
cp "$media/FFmpeg-n8.0.1/COPYING.LGPLv2.1" "$res/licenses/FFmpeg-LGPL-2.1.txt"
cp "$media/whisper.cpp-1.9.6/LICENSE" "$res/licenses/whisper-MIT.txt"
cp "$mac/gui/build-media.sh" "$res/licenses/"
cp "$pfx/lib/python3.13/LICENSE.txt" "$res/licenses/Python.txt"
# Include the exact FFmpeg source used to build the separately replaceable executable.
cp "$media/ffmpeg.tgz" "$res/licenses/FFmpeg-n8.0.1-source.tar.gz"
"$res/python/bin/python3" -I -B -c 'import sqlite3, ssl, http.server, wave, hashlib, zipfile'
"$res/bin/ffmpeg" -version >/dev/null
"$res/bin/whisper-cli" --help >/dev/null 2>&1
(cd "$res" && "$res/python/bin/python3" -E -B server.py --help >/dev/null)
ln -s /Applications "$stage/image/Applications"
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
result="$out/GameSub-LAN-macOS-$arch.dmg"
hdiutil create -quiet -format UDZO -fs HFS+ -volname 'GameSub LAN' -srcfolder "$stage/image" "$stage/result.dmg"
mv "$stage/result.dmg" "$result"
shasum -a 256 "$result"
