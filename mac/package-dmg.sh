#!/bin/sh
# Build on Apple Silicon or Intel with Xcode CLI tools, CMake, and uv installed.
set -eu
mac=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
version=$(plutil -extract CFBundleShortVersionString raw -o - "$mac/gui/Info.plist")
out="$mac/../dist/lan-$version"
arch=$(uname -m)
identity=${GAMESUB_DEVELOPER_ID_SHA1:-}
profile=${GAMESUB_NOTARY_PROFILE:-}
if [ -n "$identity" ] || [ -n "$profile" ]; then
    if [ -z "$identity" ] || [ -z "$profile" ]; then
        echo 'Formal distribution requires GAMESUB_DEVELOPER_ID_SHA1 and GAMESUB_NOTARY_PROFILE.' >&2
        exit 1
    fi
    if ! security find-identity -v -p codesigning | awk -v id="$identity" \
        '$2 == toupper(id) && /"Developer ID Application:/ {found=1} END {exit !found}'; then
        echo 'Developer ID Application certificate and private key are unavailable.' >&2
        exit 1
    fi
else
    echo 'Building an ad-hoc DMG. macOS Gatekeeper can block the first launch.' >&2
fi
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
cp "$media/ffmpeg" "$media/whisper-cli" "$media/whisper-server" "$res/bin/"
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
cp "$mac/server.py" "$mac/install_packs.py" "$mac/asr.py" "$mac/translator.py" "$mac/browser_input.py" "$mac/gui/setup.py" "$res/"
cp -R "$mac/web" "$mac/input" "$res/"
# The standalone distribution uses loader-relative libpython. No host interpreter at runtime.
uv python install 3.13.11
runtime="$(uv python find --managed-python 3.13.11)"
pfx="$("$runtime" -I -c 'import sys;print(sys.base_prefix)')"
mkdir -p "$res/python/bin" "$res/python/lib"
cp -L "$runtime" "$res/python/bin/python3"
cp -L "$pfx/lib/libpython3.13.dylib" "$res/python/lib/"
install_name_tool -id @rpath/libpython3.13.dylib "$res/python/lib/libpython3.13.dylib"
rsync -a --exclude '__pycache__' --exclude 'site-packages' --exclude 'ensurepip' --exclude 'tkinter' --exclude '_tkinter*.so' "$pfx/lib/python3.13/" "$res/python/lib/python3.13/"
cp "$media/FFmpeg-n8.0.1/COPYING.LGPLv2.1" "$res/licenses/FFmpeg-LGPL-2.1.txt"
cp "$media/whisper.cpp-1.9.6/LICENSE" "$res/licenses/whisper-MIT.txt"
cp "$mac/gui/build-media.sh" "$res/licenses/"
cp "$pfx/lib/python3.13/LICENSE.txt" "$res/licenses/Python.txt"
# Include the exact FFmpeg source used to build the separately replaceable executable.
cp "$media/ffmpeg.tgz" "$res/licenses/FFmpeg-n8.0.1-source.tar.gz"
# Sign native code from the inside out, including CPython extension modules.
set -- --force --sign "${identity:--}"
if [ -n "$identity" ]; then
    set -- "$@" --timestamp --options runtime
fi
find "$res/python/lib" -type f \( -name '*.so' -o -name '*.dylib' \) -exec codesign "$@" {} +
codesign "$@" "$res/python/bin/python3" "$res/build/AppAudio" "$res/build/recognize" "$res/bin/whisper-cli" "$res/bin/whisper-server"
if [ -n "$identity" ]; then
    set -- "$@" --entitlements "$mac/gui/audio-input.plist"
fi
codesign "$@" "$res/bin/ffmpeg"
codesign "$@" "$app"
codesign --verify --deep --strict "$app"
"$res/python/bin/python3" -I -B -c 'import sqlite3, ssl, http.server, wave, hashlib, zipfile'
"$res/bin/ffmpeg" -version >/dev/null
"$res/bin/whisper-cli" --help >/dev/null 2>&1
"$res/bin/whisper-server" --help >/dev/null 2>&1
(cd "$res" && "$res/python/bin/python3" -E -B server.py --help >/dev/null)
ln -s /Applications "$stage/image/Applications"
if [ -z "$identity" ]; then
    cat > "$stage/image/首次打开说明.txt" <<'EOF'
GameSub LAN · 本镜像使用临时签名，尚未经 Apple 公证。
发行页：https://github.com/raven1997s/gtavi-subtitles/releases
确认下载自本项目发行页后，把 App 拖入「应用程序」并尝试打开。如果提示「Apple 无法验证」，点「完成」，再到「系统设置 → 隐私与安全性」找到 GameSub LAN，点「仍要打开」并确认。
Apple 说明：https://support.apple.com/zh-cn/102445
EOF
fi
result="$out/GameSub-LAN-macOS-$arch.dmg"
hdiutil create -quiet -format UDZO -fs HFS+ -volname 'GameSub LAN' -srcfolder "$stage/image" "$stage/result.dmg"
if [ -n "$identity" ]; then
    codesign --force --timestamp --sign "$identity" "$stage/result.dmg"
    xcrun notarytool submit "$stage/result.dmg" --keychain-profile "$profile" --wait \
        --output-format json > "$stage/notary.json"
    if [ "$(plutil -extract status raw -o - "$stage/notary.json")" != "Accepted" ]; then
        echo "Notarization was not accepted; submission $(plutil -extract id raw -o - "$stage/notary.json")." >&2
        exit 1
    fi
    xcrun stapler staple "$stage/result.dmg"
    xcrun stapler validate "$stage/result.dmg"
    spctl --assess --type open --context context:primary-signature "$stage/result.dmg"
fi
mv "$stage/result.dmg" "$result"
shasum -a 256 "$result"
