#!/bin/sh
# Build portable media helpers from pinned sources, caching the results outside the app.
set -eu
out=$1
mkdir -p "$out"
cd "$out"
fetch() {
    file=$1 url=$2 sha=$3
    if ! printf '%s  %s\n' "$sha" "$file" | shasum -a 256 -c --status; then
        curl -fL --retry 4 "$url" -o "$file.part"
        mv "$file.part" "$file"
        printf '%s  %s\n' "$sha" "$file" | shasum -a 256 -c
    fi
}
fetch ffmpeg.tgz https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n8.0.1.tar.gz 679aa13a19415d5ddab91e580084e3ab20c963c8240001e5cbb955a97bdd81b1
fetch whisper.tgz https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.9.6.tar.gz 7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
export MACOSX_DEPLOYMENT_TARGET=13.0
if [ ! -x ffmpeg ]; then
    tar -xf ffmpeg.tgz
    (
        cd FFmpeg-n8.0.1
        ./configure --disable-autodetect --disable-doc --disable-debug --disable-ffplay --disable-ffprobe \
            --disable-network --disable-everything --enable-ffmpeg --enable-indev=avfoundation \
            --enable-avfoundation --enable-audiotoolbox --enable-protocol=file,pipe,fd \
            --enable-demuxer=wav,mp3,mov,matroska,ogg,flac,aiff,aac,ac3,eac3,caf,mpegts,mpegps,avi,asf,ape \
            --enable-decoder='pcm_*,aac*,ac3*,eac3*,alac,mp1*,mp2*,mp3*,flac,opus,vorbis,wmav*,ape,dca' \
            --enable-parser=aac,aac_latm,ac3,mpegaudio,opus,vorbis,flac,dca \
            --enable-encoder=pcm_s16le --enable-muxer=pcm_s16le --enable-filter=aresample,aformat,anull,pan
        make -j"$(sysctl -n hw.logicalcpu)" ffmpeg
        cp ffmpeg ../ffmpeg.new
        mv ../ffmpeg.new ../ffmpeg
    )
fi
if [ ! -x whisper-cli ] || [ ! -x whisper-server ]; then
    tar -xf whisper.tgz
    metal_flags="-DGGML_METAL=OFF"
    if [ "$(uname -m)" = "arm64" ]; then
        metal_flags="-DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON"
    fi
    cmake -S whisper.cpp-1.9.6 -B whisper-build -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF \
        $metal_flags -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=ON
    cmake --build whisper-build --target whisper-cli whisper-server --parallel
    cp whisper-build/bin/whisper-cli whisper-cli.new
    mv whisper-cli.new whisper-cli
    cp whisper-build/bin/whisper-server whisper-server.new
    mv whisper-server.new whisper-server
fi
