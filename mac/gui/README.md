# Mac 可视化主机

下载与你芯片对应的 DMG。「关于本机」中显示 Apple M 系列时选择 arm64。在 macOS 13 或更新版本中打开 DMG，把 **GameSub LAN** 拖到「应用程序」，然后启动。

1. 点击「下载四库」安装约 2.01 GiB 的官方 ZIP。安装时请为下载和解压预留至少 5 GiB 空间。中断后再次点击下载可续传。已有文件可用「导入 ZIP」选择两份原版压缩包；已有解压目录可直接点「使用已有文件夹」。
2. 选择 Mac 麦克风、正在运行的串流应用或录音文件。麦克风和应用声音首次使用时需要 macOS 麦克风或屏幕与系统音频录制权限。
3. 点击「启动字幕服务」。默认启用警台 FFT 和本地人声原文转写（包括未入库对白），首次开启转写会下载约 60 MB 的多语模型，也可以选择已有的 whisper.cpp GGML 模型。在无网络时可关闭转写，仅使用已安装的四库。
4. 点击「复制网址」，在同一局域网的 iPhone 或 iPad 用 Safari 打开。识别进行期间保持主机窗口和 Mac 运行。

资源安装在用户目录 `~/Library/Application Support/GameSub LAN/`，选用现有目录时直接从该目录读取。当前发行物使用临时签名，未经过 Apple Developer ID 公证；受管理的 Mac 可能限制运行。该版本提供本地处理，初次下载资源和模型需要网络。

## 开发者重建 DMG

安装 Xcode Command Line Tools、CMake、uv，运行 `./mac/package-dmg.sh`。脚本为当前架构编译生成 `dist/GameSub-LAN-macOS-<架构>.dmg`。首次构建会下载并缓存带 SHA-256 校验的 FFmpeg 8.0.1 与 whisper.cpp 1.9.6 源码。Python 3.13.11 来自 uv 管理的可重定位 CPython。包内已带上述运行时，可在用户机器上直接运行。

包内 FFmpeg 使用 AVFoundation 输入和常用音频解码器，覆盖 WAV、AIFF、MP3、AAC/M4A、FLAC、Ogg/Opus、MOV/MP4 和 Matroska 等。可支持的组合取决于容器和音轨编码。通过「应用声音」可识别其他播放器能解码的音源。应用 Resources/licenses 随附媒体组件的许可证、FFmpeg 对应源代码和构建脚本。

发布前可运行 `python3 mac/gui/test_bundle.py "/Volumes/GameSub LAN/GameSub LAN.app"` 检查镜像内服务和签名。添加 `--packs 四库目录 --model 模型路径 --known 已入库音频.wav --unknown 库外人声.wav` 可实际验证两类字幕。
