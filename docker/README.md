# Docker 部署指南

适用于 **Windows、Linux 以及 Intel Mac**（也可在 Apple Silicon Mac 上运行）。字幕库与语音模型保存在运行 Docker 的电脑上，手机或平板只需要浏览器即可观看。

- Windows / macOS：安装 [Docker Desktop](https://docs.docker.com/get-docker/)
- Linux：安装 Docker Engine 与 Compose v2

---

## 1. 快速开始（使用预构建镜像）

1. 启动 Docker，新建一个空文件夹，下载 [compose.yaml（lan-1.3.0）](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/compose.yaml) 与对应 CPU 架构的镜像包放进同一目录（保持原文件名）：

   | 电脑处理器架构 | 镜像下载 | 导入命令 |
   | --- | --- | --- |
   | **Intel / AMD（x86_64）** | [gtavi-subtitles-linux-amd64.tar.gz](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/gtavi-subtitles-linux-amd64.tar.gz) | `docker load -i gtavi-subtitles-linux-amd64.tar.gz` |
   | **Apple M 系列 / ARM64** | [gtavi-subtitles-linux-arm64.tar.gz](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/gtavi-subtitles-linux-arm64.tar.gz) | `docker load -i gtavi-subtitles-linux-arm64.tar.gz` |

2. 在该文件夹中打开终端（Windows 可在资源管理器地址栏输入 `powershell` 回车），先执行上表对应的 `docker load` 命令导入镜像。
3. 启动服务：

   ```sh
   docker compose up --no-build --pull never
   ```

   首次启动会自动下载字幕库与语音模型，下载中断后重新执行同一命令即可续传。看到终端输出 `http://localhost:8765/input#...` 收音链接后，即表示服务就绪。

---

## 2. 收音并观看字幕

1. **打开收音页（必须在运行 Docker 的电脑上）**：
   - 复制终端里以 `http://localhost:8765/input#` 开头的完整链接到本机浏览器打开。
   - 点击 **「开始收音」** 并允许浏览器使用麦克风，让麦克风能清晰听到电视或音箱的游戏声音，保持该标签页开启。
2. **打开字幕页**：
   - **同一台电脑**：另开一个标签页，访问 `http://localhost:8765/`。
   - **iPhone / iPad / 其他设备**：连到同一家庭网络，在浏览器访问 `http://<电脑局域网IP>:8765/`（例如 `http://192.168.1.20:8765/`）。若系统弹出防火墙询问，请允许可信局域网访问 `8765` 端口。
3. **副屏操作**：
   - 横放手机或平板可获得更大字幕区；顶栏支持 **整轨、听写、显示（字号 / 仅中文 / 纯黑 OLED）、同步、全屏**。iOS Safari 可通过「分享 → 添加到主屏幕」实现无地址栏全屏。

### 常用运维命令

| 场景 | 命令 |
| --- | --- |
| 前台停止 | 在终端按 `Ctrl + C` |
| 后台运行 | `docker compose up -d --no-build --pull never` |
| 查看收音链接与日志 | `docker compose logs -f subtitles` |
| 停止并移除容器 | `docker compose down` |

数据默认持久化在同目录的 `resources/` 文件夹中。

---

## 3. 配置项与按需安装（`.env` 环境变量）

可在 `compose.yaml` 同目录下创建 `.env` 文件自定义行为：

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `SUBTITLE_POLICE` | `1` | 设为 `0` 时仅安装基础三库（电台 / 音乐 / NPC），体积小、启动快；后续改为 `1` 并重启即可无缝追加警台库，不会覆盖已有数据 |
| `SUBTITLE_ASR` | `1` | 设为 `0` 时关闭本地 Whisper 库外人声听写，仅运行声学指纹字幕库 |
| `SUBTITLE_DATA` | `./resources` | 自定义字幕库与模型的数据目录路径（目录内含 `mac/` 与模型文件） |
| `SUBTITLE_MEDIA` | `./media` | 本地测试音频挂载目录（只读映射至容器内 `/media`） |
| `SUBTITLE_IMAGE` | `ghcr.io/raven1997s/gtavi-subtitles:lan-1.3.0` | 覆盖使用的镜像标签 |

---

## 4. 复用已有数据与纯离线启动

- **复用已解包的四库**：把 `radio/`、`music/`、`npc/`、`police/` 放入 `resources/mac/` 目录即可直接识别。
- **复用官方 ZIP**：把上游发布的 `base_packs.zip` 和 `police_pack.zip` 放入 `resources/`，容器启动时会校验 SHA-256 并自动解包，原始 ZIP 不会被删除（[上游资源下载](https://github.com/cuicui-V5/gtavi-radio-zh-android/releases/tag/packs-v1.0.0)）。
- **复用语音模型**：将 `ggml-base-q5_1.bin`（[whisper.cpp 模型](https://huggingface.co/ggerganov/whisper.cpp)）与 `ggml-silero-v6.2.0.bin`（[VAD 模型](https://huggingface.co/ggml-org/whisper-vad)）放入 `resources/`。
- **纯离线运行**：当镜像与上述资源全部就绪后，直接运行 `docker compose up --no-build --pull never` 即可完全离线启动。

> *说明：本地 Whisper 仅对未命中四库的可辨识人声做原语种转写（展开顶栏「听写」可随时查看实时转写流）；在强环境噪音、多人重叠对白或极短语句下准确率会有所下降。*

---

## 5. 进阶用法与从源码构建

### 回放本地录音文件
把测试音频放在 `media/game.wav`（先停掉占用 `8765` 端口的现有容器），然后运行：

```sh
docker compose run --rm --service-ports subtitles --file /media/game.wav --police-fft
```

### 从宿主机管道输入原始 PCM
将 **48 kHz 双声道 PCM16LE** 音频流通过标准输入送入容器：

```sh
docker compose run --rm --service-ports -T subtitles --pcm-stdin --police-fft
```

*(macOS 上若希望直接捕获 PS Remote Play 等单个应用的声音，推荐直接使用 [Mac 图形版](../mac/gui/README.md) 或 [Mac 命令行版](../mac/README.md)。)*

### 从源码构建镜像

```sh
git clone https://github.com/raven1997s/gtavi-subtitles.git
cd gtavi-subtitles
docker compose up --build
```

首次构建会在容器内编译 CPU 版 `whisper.cpp` 与四库识别引擎（通过 KissFFT 加速警台波形对齐），并自动下载字幕库与语音模型，请预留 **6 GiB 以上**可用磁盘空间。
