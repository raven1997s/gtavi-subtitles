#!/bin/sh
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export PATH="${PATH}:/opt/homebrew/bin:/usr/local/bin"
build="$dir/build"
core="$dir/../app/src/main/cpp"
if [ ! -x "$build/recognize" ] || [ "$dir/recognize.cpp" -nt "$build/recognize" ] ||
   [ "$dir/CMakeLists.txt" -nt "$build/recognize" ] ||
   [ -n "$(find "$core" -type f -newer "$build/recognize" -print -quit)" ]; then
    if ! command -v cmake >/dev/null 2>&1; then
        echo "首次构建或源码更新需要 CMake，请先运行 brew install cmake。" >&2
        exit 1
    fi
    cmake -S "$dir" -B "$build" -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF
    cmake --build "$build" --config Release --target recognize --parallel
fi
for arg in "$@"; do
    case "$arg" in
        --app-audio|--app-audio=*)
            if [ ! -x "$build/AppAudio" ] || [ "$dir/AppAudio.swift" -nt "$build/AppAudio" ]; then
                xcrun swiftc -parse-as-library -O "$dir/AppAudio.swift" -o "$build/AppAudio"
            fi
            break
            ;;
    esac
done
exec python3 "$dir/server.py" "$@"
