# Mac 可视化主机

适用于 macOS 13 或更新版本的 M 系列 Mac，包括 Mac mini。可以在苹果菜单的「关于本机」查看芯片和系统版本。

1. [下载 GameSub LAN 安装包](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/GameSub-LAN-macOS-arm64.dmg)。打开 DMG，把 **GameSub LAN** 拖到「应用程序」，然后启动。如果看到「Apple 无法验证」，按[首次打开说明](#第一次打开时出现apple-无法验证)操作。
2. 点「快速安装：基础三库（141 MB）」，安装电台、音乐和路人对话。想同时识别警台播报，可以直接点「下载完整四库」，安装请预留至少 5 GiB 空间。

<img src="../docs/mac-console-setup.png" width="435" alt="Mac 主窗口首次使用时提供下载四库、导入 ZIP 和选择已有文件夹">

图为早期版本的首次安装界面。先装基础三库的用户可以在「字幕资源」里点「追加警台库（1.87 GB）」。下载会显示进度，支持续传，并沿用系统代理设置。已有文件可用「导入 ZIP」或「使用已有文件夹」。

## 选择声音来源

- **PS5 接电视外放。** 在 GameSub LAN 选「Mac 麦克风」，把麦克风放到电视或音箱旁。首次启动时按提示授权麦克风。若窗口有收音音量条，播放游戏时可以用它确认收到声音。
- **Mac mini 用 PS Remote Play。** 先用 PS Remote Play 连接 PS5，确认串流窗口有游戏声音，再在 GameSub LAN 选「应用声音」→「选择应用…」→「PS Remote Play」。首次使用时按提示授权屏幕与系统音频录制。游戏声来自 Mac 上其他应用时，也用这个入口选择对应应用。 [PlayStation 下载和连接说明](https://www.playstation.com/zh-hans-cn/support/games/playstation-remote-play-on-pc-and-mac/)
- **外接 USB 麦克风、采集卡或声卡。** 在「系统设置 → 声音 → 输入」选外接设备，再在 GameSub LAN 选「Mac 麦克风」。如果 GameSub LAN 有设备下拉菜单，也可以直接在窗口里选。Mac 自带的 HDMI 口用于输出，若要从游戏主机的 HDMI 取声，请通过采集卡将声音送入 Mac。 [Apple 的 HDMI 端口说明](https://support.apple.com/zh-cn/108928)
- **用录音或视频试字幕。** 选「录音文件」→「选择文件…」，打开已有音频或带声轨的视频。

## 启动并观看字幕

点击「启动字幕服务」。若已安装警台库，默认启用警台 FFT；本地人声原文转写优先通过常驻 `whisper-server` 保持模型常驻内存以降低延迟（Apple Silicon 构建默认开启 Metal GPU 加速），首次开启转写会下载约 60 MB 的多语模型，也可以选择已有的 whisper.cpp GGML 模型。在无网络时可关闭转写，仅使用已安装的字幕库。

如需对库外人声显示实时中文翻译，可在控制台开启「库外人声翻译（可选）」，填写 OpenAI 兼容接口地址（如本地 Ollama / LM Studio 或云端服务）、模型名与可选 API Key（仅保存在内存中，退出即清除）。

窗口显示「字幕服务运行中」后，在同一台 Mac 点「打开字幕页」，也可以在本机浏览器访问显示的地址（8765 端口被占用时会自动顺延至可用端口）。

要用 iPhone 或 iPad 做副屏，先连到和 Mac 相同的家庭网络，用相机扫窗口里的二维码（默认优先使用稳定的局域网 IPv4 地址，也可一键切换 `.local` 备用地址），或在 Safari 输入窗口显示的网址。网页端顶栏「显示」菜单可调节字号、切换仅看中文与纯黑 OLED 模式。弱网短断线时字幕页会自动重连。识别期间保持 GameSub LAN 和 Mac 运行。

<img src="../docs/mac-console-running.png" width="500" alt="字幕服务运行中的 Mac 窗口，显示连接二维码、字幕网址和打开字幕页按钮">

图为警台录音测试时的 Mac 窗口。请使用自己 Mac 上显示的二维码或网址。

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
