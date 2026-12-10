FROM python:3.12-slim-bookworm AS base
RUN sed -i 's|http://deb.debian.org|https://deb.debian.org|g' /etc/apt/sources.list.d/debian.sources

FROM base AS build
RUN apt-get -o Acquire::Retries=3 update && apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    build-essential cmake curl libkissfft-dev libsqlite3-dev zlib1g-dev && rm -rf /var/lib/apt/lists/*
RUN curl -fL --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.9.6 -o /tmp/whisper.tgz \
    && echo '7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445  /tmp/whisper.tgz' | sha256sum -c - \
    && mkdir /tmp/whisper && tar -xzf /tmp/whisper.tgz --strip-components=1 -C /tmp/whisper \
    && cmake -S /tmp/whisper -B /build/whisper -DCMAKE_BUILD_TYPE=Release \
        -DGGML_NATIVE=OFF -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=ON \
    && cmake --build /build/whisper --target whisper-cli whisper-server --parallel 2
WORKDIR /src
COPY app/src/main/cpp app/src/main/cpp
COPY mac/CMakeLists.txt mac/recognize.cpp mac/test_recognize.py mac/test_police_fft.cpp mac/
RUN cmake -S mac -B /build/radio -DCMAKE_BUILD_TYPE=Release \
    && cmake --build /build/radio --parallel 2 && ctest --test-dir /build/radio --output-on-failure

FROM base
RUN apt-get -o Acquire::Retries=3 update && apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    ffmpeg libkissfft-float131 libgomp1 && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/subtitles
COPY --from=build /build/whisper/bin/whisper-cli /usr/local/bin/whisper-cli
COPY --from=build /build/whisper/bin/whisper-server /usr/local/bin/whisper-server
COPY --from=build /tmp/whisper/LICENSE /usr/share/doc/whisper-cli/LICENSE
COPY --from=build /build/radio/recognize /usr/local/bin/recognize
COPY mac mac
COPY docker/launch.py docker/launch.py
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
EXPOSE 8765
ENTRYPOINT ["python3", "docker/launch.py"]
CMD ["--browser-input", "--police-fft"]
