# Mac 命令行字幕指南

Mac 读取游戏声音，在本机识别电台节目、歌曲、NPC 对话和警台播报。Mac 的浏览器和同一局域网下的 iPhone、iPad 都可以看中英字幕、浏览整轨并调整字幕快慢。手机只接收字幕和时间位置，四个资源库放在 Mac 上。

图形化操作可直接使用 Mac 安装包；Windows / Linux 或 Docker Desktop 用户参见 Docker 版。[Mac 图形版](gui/README.md) · [Docker 版](../docker/README.md)

## 第一次启动

在 Mac 的终端运行。需要 Xcode Command Line Tools、Python 3.9+、CMake 3.22+；麦克风和文件回放使用 FFmpeg。若尚未安装 Apple 编译工具，先运行 `xcode-select --install` 并完成系统安装。已安装 Homebrew 的机器可这样准备依赖。

```sh
brew install cmake ffmpeg python
git clone https://github.com/raven1997s/gtavi-subtitles.git
cd gtavi-subtitles
```

从原项目的资源发行页下载 `base_packs.zip` 和 `police_pack.zip` 到「下载」目录，保留 ZIP。两个文件合计约 2.01 GiB，展开后另占约 2.24 GiB。 [下载四库资源](https://github.com/cuicui-V5/gtavi-radio-zh-android/releases/tag/packs-v1.0.0)

```sh
python3 mac/install_packs.py ~/Downloads/base_packs.zip ~/Downloads/police_pack.zip
./mac/start.command --police-fft
```

默认使用 Mac 当前的音频输入。首次使用麦克风时按 macOS 提示授权。Mac mini 可以接入 USB 麦克风、带麦克风的耳机或已有音频采集设备。声音已经在 Mac 上播放时，也可以用下方的应用声音模式。

保持终端打开，在本机浏览器访问 `http://localhost:8765/` 即可看字幕。用 iPhone 或 iPad 时，连到同一局域网，在 Safari 打开终端打印的网址，例如 `http://my-mac.local:8765/`。若 `.local` 名称无法解析，换成 Mac 在「系统设置 → 网络」中显示的局域网 IP。macOS 防火墙询问时允许局域网入站连接。

网页显示「监听中」后，播放已入库的内容。锁定后会显示所属资源库、双语台词和说话人；「整轨字幕」可手动浏览，「字幕同步」用来补偿电视相对于 Mac 音源的快慢。回放结束、信号中断或断开连接时会清掉旧字幕。按 Ctrl+C 停止主机。

将 iPhone 或 iPad 横放，主字幕区会优先使用可用空间。顶部的「整轨」「听写」「同步」可随时打开或收起；较宽的横屏会在右侧显示工具面板，较窄的横屏可向下查看。切回竖屏时继续跟随同一条音轨。升级主机后刷新 Safari 即可使用新版布局。

<img src="docs/landscape-ipad.png" width="680" alt="平板横屏尺寸下，左侧为警台中英字幕，右侧为可滚动的整轨字幕列表">

图为警台参考录音在 iPad 横屏尺寸的 WebKit 窗口中的回放画面。

## 选择音频源

- **直接听 Mac 上的游戏或串流应用。** macOS 13+ 可按 bundle ID 捕获正在运行的应用。先启动串流并确认 Mac 能听见游戏声音。以下示例以本地安装的 PS Remote Play 为例，应用名称以 Finder 显示为准。这条路径需要可用显示器，并要在 Mac 上允许「屏幕与系统音频录制」。采集器仅向识别引擎交付音频。

```sh
remote_id=$(osascript -e 'id of app "PS Remote Play"')
./mac/start.command --app-audio "$remote_id" --police-fft
```

- **选麦克风或采集卡。** 用下面的 FFmpeg 命令查看 AVFoundation 的音频设备列表，按音频编号选择。列表命令打印设备后以错误结束属于 FFmpeg 的正常行为。默认送入引擎的是 48 kHz 双声道，单麦可用 `--channels 1`。

```sh
ffmpeg -hide_banner -f avfoundation -list_devices true -i ""
./mac/start.command --device 0 --channels 1 --police-fft
```

- **回放本地录音。** 下面的命令按实时节奏读文件，适合复测相同片段。它只将声音送入识别器，电视或播放器另行发声。

```sh
./mac/start.command --file "/路径/游戏录音.wav" --police-fft
```

- **添加到 iPhone / iPad 主屏。** 在 Safari 的分享菜单选择「添加到主屏幕」。普通局域网 HTTP 即可看字幕；需要 HTTPS 时，传入与访问主机名匹配、且手机已信任的证书和私钥路径，例如 `./mac/start.command --cert lan.pem --key lan-key.pem --police-fft`。主屏快捷方式仍需连到运行中的 Mac。
- **升级资源。** 安装器先在临时目录解包并检查条目、文件头及清单，随后发布整个目录。升级时可用 `--dest ~/Gamesub/packs-v2` 安装到新目录，再用 `--packs ~/Gamesub/packs-v2` 启动。旧目录可直接用于回退。有匹配版本的 NPC 对话上下文和警台频谱模板时会一起加载。
- **网络范围。** 默认监听 Mac 的所有 IPv4 接口，局域网内能连接这个端口的设备均可观看。仅在本机试用可加 `--bind 127.0.0.1`。此版本面向可信局域网。

## 四库外的人声

原生命令行可通过 `--asr-model /路径/ggml-base-q5_1.bin` 开启本地 Whisper，`--whisper-cli` 可指定程序。图形版和 Docker 可自动准备模型。未命中四库时，清晰对白以原语种显示；展开「持续人声听写」还可在音乐或电台锁定期间单独查看听写结果。手动调节「字幕同步」用于已有音轨的字幕时间轴。通用转写需要积累一段声音，推理延迟和识别率取决于主机和混音。

## 警台加速与验证

`--police-fft` 启用 Apple Accelerate 的批量波形对齐。引擎使用原点乘核对有可能胜出的偏移，并保留原先的归一化和错位对照。去掉该参数可切回原算法。该模式为每个识别会话按需分配约 384 KiB 的 FFT 工作区，另有 Accelerate 计划开销。实验保护范围还没有覆盖所有浮点输入的形式证明。

在 M1 Pro 上，16 条发行警台模板的 992 次单候选对照，接受状态、位置、相关分和错位对照分值全部一致。常规组按模板的中位加速为 59～77 倍。在四库同时开启、同一段 65.4 秒八轨警台参考回放中，按原版／FFT／FFT／原版交替运行，单轮识别 P95 为 **89.20 → 52.22 ms（1.71 倍）**。四次均认出相同的七条，另有一条始终没有锁定。第一次原版与其他轮次有六个窗口状态差异，重复运行原版也出现了该差异。100 倍仍是优化目标。上述时长仅计原生识别步骤，用户实际看到字幕的延迟还需在电视和移动设备上同时采样。

开发者可用独立构建目录运行回归，再任选发行包中的警台轨号做逐字段对比。

```sh
cmake -S mac -B mac/build/tests -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build mac/build/tests --parallel
ctest --test-dir mac/build/tests --output-on-failure
python3 -m unittest discover -s mac -p test_server.py
mac/build/tests/test_police_fft resources/mac/police 412814 1051788 695912
```

横屏布局回归可另用 Playwright 的 WebKit 执行 `node mac/tests/test-landscape.cjs`，覆盖旋转、字幕滚动及工具面板。该测试仅供开发使用。
