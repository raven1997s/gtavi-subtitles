# 用 Docker 开字幕

Mac、Windows 可以使用 Docker Desktop；Linux 可以使用 Docker Engine 和 Compose v2。四个识别库与通用语音模型保存在运行 Docker 的电脑上。iPhone 和 iPad 只需 Safari。[安装 Docker](https://docs.docker.com/get-docker/)

## 下载并启动

1. 启动电脑上的 Docker。在一个空文件夹里保存 [compose.yaml](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/compose.yaml)，再从下表下载适合这台电脑的镜像包，放进同一文件夹。保留压缩包的原文件名。
2. 在这个文件夹打开终端，运行与你下载的文件对应的导入命令。Windows 用户可以在文件资源管理器的地址栏输入 `powershell` 后回车。

   | 电脑的处理器 | 下载 | 导入命令 |
   | --- | --- | --- |
   | Intel 或 AMD | [下载 amd64 镜像](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/gtavi-subtitles-linux-amd64.tar.gz) | `docker load -i gtavi-subtitles-linux-amd64.tar.gz` |
   | Apple M 系列或其他 ARM64 | [下载 arm64 镜像](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/gtavi-subtitles-linux-arm64.tar.gz) | `docker load -i gtavi-subtitles-linux-arm64.tar.gz` |

3. 在同一个终端运行 `docker compose up --no-build --pull never`。首次启动会下载字幕资源和语音模型。等终端显示收音链接，再打开浏览器。

## 收音并观看字幕

1. **在运行 Docker 的电脑上**打开终端里以 `http://localhost:8765/input#` 开头的完整链接，点「开始收音」并允许使用麦克风。让麦克风能听到游戏声音，保持这个页面打开。
2. **选择字幕显示设备。**

   - **同一台电脑。** 在浏览器另开一个标签，访问 `http://localhost:8765/`。
   - **手机或平板。** 连到同一家庭网络，在 Safari 输入 `http://电脑的局域网IP:8765/`。例如电脑的 IP 是 `192.168.1.20`，就打开 `http://192.168.1.20:8765/`。局域网 IP 可在电脑的网络设置中查看。电脑首次出现防火墙提示时允许可信局域网访问此端口。

终端按 Ctrl+C 停止；后台启动用 `docker compose up -d`，再用 `docker compose logs -f subtitles` 查看收音链接。停止服务可运行 `docker compose down`。资源会保存在项目的 `resources/` 下。

## 从源码构建

1. 下载并解压这个项目，或者运行 `git clone https://github.com/raven1997s/gtavi-subtitles.git`。在有 `compose.yaml` 的目录打开终端。
2. 运行 `docker compose up --build`。第一次会编译 CPU 版 whisper.cpp 与四库识别引擎，再从官方来源下载两个资源 ZIP 和多语言模型。为镜像、安装过程和资源预留约 6 GiB 以上可用空间。下载中断后重新执行同一命令即可续传。已安装的四库可直接复用。启动后，按上面的步骤打开收音页和字幕页。

## 已有数据和离线使用

- 想先安装电台、音乐和路人对话时，在 `compose.yaml` 同目录的 `.env` 加上 `SUBTITLE_POLICE=0` 后启动。之后要加警台库，把它改为 `SUBTITLE_POLICE=1`，用同一数据目录重新运行 `docker compose up --no-build --pull never`。
- 已有当前版本的 Mac 四库时，可把 `radio/`、`music/`、`npc/`、`police/` 放在 `resources/mac/`。也可把原版 `base_packs.zip` 和 `police_pack.zip` 放在 `resources/`，启动时会校验 SHA-256 并解包。手动放入的 ZIP 会保留。 [上游资源](https://github.com/cuicui-V5/gtavi-radio-zh-android/releases/tag/packs-v1.0.0)
- 已有模型时，可把 `ggml-base-q5_1.bin` 和 `ggml-silero-v6.2.0.bin` 放到 `resources/`。未收录的可辨识人声交给本地语音模型；四库命中时使用原版字幕；展开「持续人声听写」可同时查看所收混合音频的原语种转写。环境声、重叠对白、很短的语句可能无法准确转写。可设置 `SUBTITLE_ASR=0` 仅运行四库。 [Whisper 多语言模型](https://huggingface.co/ggerganov/whisper.cpp) · [语音活动检测模型](https://huggingface.co/ggml-org/whisper-vad)
- 默认资源路径可通过项目目录的 `.env` 设置 `SUBTITLE_DATA`；路径指向包含 `mac/` 和模型的目录。镜像和资源准备好后可用 `docker compose up --no-build --pull never` 离线启动。首次使用发布镜像归档时，先在相同 CPU 架构的机器上执行 `docker load -i 路径/镜像.tar.gz`。
- 如需处理文件，把录音放在 `media/game.wav`。先停掉当前占用 8765 端口的实例，再运行 `docker compose run --rm --service-ports subtitles --file /media/game.wav --police-fft`。可通过 `SUBTITLE_MEDIA` 指定其他只读媒体目录。
- 如需把宿主外部采集器的原始数字音频交给容器，将 **48 kHz 双声道 PCM16LE** 接入 `docker compose run --rm --service-ports -T subtitles --pcm-stdin --police-fft` 的标准输入。macOS 上按单个应用捕获 Remote Play 声音也可直接使用原生 Mac 入口。 [Mac 使用指南](../mac/README.md)

Docker 版通过 KissFFT 加速警台波形对齐并沿用相同的精算核验。镜像内的编译测试覆盖四库锁定和波形对照；具体设备性能取决于分配的 CPU 和内存。
