# Mac 可视化主机

从[发行页](https://github.com/raven1997s/gtavi-subtitles/releases/tag/lan-1.2.2)下载 Apple Silicon 版 DMG。苹果菜单的「关于本机」中会显示 M 系列芯片。在 macOS 13 或更新版本中打开 DMG，把 **GameSub LAN** 拖到「应用程序」，然后启动。

<img src="../docs/mac-console-setup.png" width="435" alt="Mac 主窗口首次使用时提供下载四库、导入 ZIP 和选择已有文件夹">

1. 点击「下载四库」安装约 2.01 GiB 的官方 ZIP。安装时请为下载和解压预留至少 5 GiB 空间。中断后再次点击下载可续传。已有文件可用「导入 ZIP」选择两份原版压缩包；已有解压目录可直接点「使用已有文件夹」。
2. 选择 Mac 麦克风、正在运行的串流应用或录音文件。麦克风和应用声音首次使用时需要 macOS 麦克风或屏幕与系统音频录制权限。
3. 点击「启动字幕服务」。默认启用警台 FFT 和本地人声原文转写（包括未入库对白），首次开启转写会下载约 60 MB 的多语模型，也可以选择已有的 whisper.cpp GGML 模型。在无网络时可关闭转写，仅使用已安装的四库。
4. 窗口显示「字幕服务运行中」后，让 iPhone 或 iPad 连接同一 Wi-Fi，用相机扫窗口里的二维码。也可以点击「复制网址」分享，或点击「打开字幕页」先在 Mac 上查看。识别期间保持主机窗口和 Mac 运行。

<img src="../docs/mac-console-running.png" width="500" alt="新 Mac 主窗口运行时显示的连接二维码、字幕网址和停止服务按钮">

图中网址由测试主机生成，请扫描自己 Mac 窗口上的二维码。

从旧版本升级时，先停止服务、退出应用，再替换「应用程序」中的 GameSub LAN。重新打开后会沿用原库、模型和选项。

资源安装在用户目录 `~/Library/Application Support/GameSub LAN/`，选用现有目录时直接从该目录读取。当前发行物使用临时签名，未经过 Apple Developer ID 公证；受管理的 Mac 可能限制运行。该版本提供本地处理，初次下载资源和模型需要网络。

## 第一次打开时出现「Apple 无法验证」

如果刚才从本项目的 [GitHub 发行页](https://github.com/raven1997s/gtavi-subtitles/releases) 下载了临时签名版，macOS 可能显示「未打开 GameSub LAN.app」。确认来源后，在提示中点「完成」，把 App 拖进「应用程序」，在那里双击一次。随后打开 **系统设置 → 隐私与安全性**，向下找到 GameSub LAN 对应的提示，点 **仍要打开**，按系统提示确认。这个选项通常只在最近一次尝试后约一小时内显示。如果要核对下载文件，可在终端输入 `shasum -a 256`、空一格，把 DMG 拖进终端后按回车，与同一发行页的 `SHA256SUMS.txt` 比对。组织管理的 Mac 可能需要管理员协助。 [Apple 官方说明](https://support.apple.com/zh-cn/102445)

## 开发者重建 DMG

安装 Xcode Command Line Tools、CMake、uv，运行 `./mac/package-dmg.sh`。脚本为当前架构编译生成 `dist/lan-<版本>/GameSub-LAN-macOS-<架构>.dmg`。首次构建会下载并缓存带 SHA-256 校验的 FFmpeg 8.0.1 与 whisper.cpp 1.9.6 源码。Python 3.13.11 来自 uv 管理的可重定位 CPython。包内已带上述运行时，可在用户机器上直接运行。

包内 FFmpeg 使用 AVFoundation 输入和常用音频解码器，覆盖 WAV、AIFF、MP3、AAC/M4A、FLAC、Ogg/Opus、MOV/MP4 和 Matroska 等。可支持的组合取决于容器和音轨编码。通过「应用声音」可识别其他播放器能解码的音源。应用 Resources/licenses 随附媒体组件的许可证、FFmpeg 对应源代码和构建脚本。

发布前可运行 `python3 mac/gui/test_bundle.py "/Volumes/GameSub LAN/GameSub LAN.app"` 检查镜像内服务和签名。添加 `--packs 四库目录 --model 模型路径 --known 已入库音频.wav --unknown 库外人声.wav` 可实际验证两类字幕。

### 正式签名和 Apple 公证

在装有有效 **Developer ID Application** 证书及配对私钥的 Mac 上运行。先通过 Xcode 的 `notarytool store-credentials` 在本机钥匙串中保存公证凭证。用 `security find-identity -v -p codesigning` 获取所选 Developer ID Application 的 SHA-1 指纹。下方两项只引用证书指纹与钥匙串配置名。 [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

```sh
GAMESUB_DEVELOPER_ID_SHA1='Developer ID Application 证书的 SHA-1 指纹' \
GAMESUB_NOTARY_PROFILE='已存储的 notarytool 配置名' \
./mac/package-dmg.sh
```

正式构建会对内置扩展、运行时、采集器和 App 依次应用 Developer ID 签名、Hardened Runtime 与安全时间戳，再签名 DMG，送 Apple 公证并附加、验证公证票据。全部通过后生成发行文件。缺少其中一项配置或平台拒绝公证时，构建会报错退出。两项均省略时生成临时签名测试包，镜像内附首次打开说明。
