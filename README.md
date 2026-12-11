<div align="center">

# GTA VI 中英字幕副屏

**本地离线声学指纹识别 · Mac / Docker 局域网字幕主机 · iPhone / iPad 横屏 OLED 副屏**

[![Latest Release](https://img.shields.io/github/v/release/raven1997s/gtavi-subtitles?label=Release&color=2563EB)](https://github.com/raven1997s/gtavi-subtitles/releases/latest)
[![macOS](https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon-111827?logo=apple&logoColor=white)](mac/gui/README.md)
[![Docker](https://img.shields.io/badge/Docker-Win%20%2F%20Linux%20%2F%20Mac-2496ED?logo=docker&logoColor=white)](docker/README.md)
[![Engine](https://img.shields.io/badge/Core-C%2B%2B20%20Shared%20Engine-00599C?logo=cplusplus&logoColor=white)](DEV_GUIDE.md)

[下载安装包](https://github.com/raven1997s/gtavi-subtitles/releases/latest) · [Mac 图形版指南](mac/gui/README.md) · [Docker 指南](docker/README.md) · [Mac 命令行](mac/README.md) · [开发者文档](DEV_GUIDE.md)

</div>

---

一台电脑就能实时收音、识别并推送 **GTA VI** 中英双语字幕；打开同一局域网下的 **iPhone、iPad 或电脑浏览器**，即可横放在电视旁作为无广告、低延迟的字幕副屏。

- **四库声学指纹精准匹配**：覆盖电台节目、音乐歌词、路人 NPC 对话与警台播报，支持先装 **141 MB 基础三库**快速上手，随时追加警台扩展库。
- **库外对白自动听写与可选翻译**：遇到未收录人声时，自动调用本地 `whisper.cpp`（Apple Silicon 支持 Metal 加速与常驻低延迟推理）转写原文，并可在控制台按需开启 OpenAI 兼容接口实时翻译为中文。
- **为副屏而生的横屏体验**：支持扫码直连、字号调节、仅看中文、纯黑防烧屏 OLED 模式、全屏显示、整轨字幕浏览、时间轴微调与弱网无感重连。
- **灵活适配多种收音场景**：支持 Mac 麦克风（含设备切换与实时音量条）、PS Remote Play 应用内录、外接 USB 麦/采集卡、录音文件回放，以及 Docker 浏览器麦克风收音。

## 效果预览

<table>
  <tr>
    <td align="center" width="42%">
      <img src="mac/docs/mac-console-running.png" alt="GameSub LAN Mac 图形控制台，展示实时状态、连接二维码与字幕页入口" width="320">
      <br>
      <sub>Mac 图形控制台（GameSub LAN）：选音源、一键启停、扫码直连</sub>
    </td>
    <td align="center" width="58%">
      <img src="mac/docs/landscape-phone.png" alt="iPhone 横屏副屏，警台播报与中英双语字幕同时显示" width="460">
      <br>
      <sub>iPhone 横屏字幕副屏（警台参考录音实测画面）</sub>
    </td>
  </tr>
</table>

<details>
<summary>查看更多截图（iPad 横屏整轨字幕视图）</summary>
<br>
<p align="center">
  <img src="mac/docs/landscape-ipad.png" alt="iPad 横屏尺寸下，左侧为中英双语字幕，右侧为可滚动的整轨字幕列表" width="680">
</p>
</details>

## 按手头的设备选择方案

| 你的设备条件 | 推荐方案 | 收音方式 | 安装指南 |
| --- | --- | --- | --- |
| **Apple Silicon Mac**（M 系列，macOS 13+），电视可外放或有外接麦 | **GameSub LAN（Mac 图形版）** | Mac 内置 / 外接 USB 麦克风 | [查看 Mac 图形版指南](mac/gui/README.md) |
| **Mac mini**（M 系列，手边无麦克风）+ **PS5** | **GameSub LAN + PS Remote Play** | 直接捕获 PS Remote Play 应用声音 | [查看应用声音配置](mac/gui/README.md#3-选择声音来源) |
| **Windows / Linux** 或 **Intel Mac** | **Docker 版** | 电脑浏览器打开本地收音页 | [查看 Docker 指南](docker/README.md) |
| 偏好终端操作或需要脚本/自动化集成 | **Mac 命令行版** | 命令行指定麦克风、应用或录音文件 | [查看 Mac 命令行指南](mac/README.md) |

> 本仓库同时保留原版 **Android 离线副屏 App** 源码（与 Mac / Docker 共享同一套 C++20 核心识别引擎），相关构建与架构细节见 [DEV_GUIDE.md](DEV_GUIDE.md)。

## 快速开始

### 方式一：Mac 图形版（推荐 M 系列 Mac）

1. 前往 [GitHub Releases](https://github.com/raven1997s/gtavi-subtitles/releases/latest) 下载 `GameSub-LAN-macOS-arm64.dmg`，将 **GameSub LAN** 拖入「应用程序」并打开。
   - 首次启动若遇「Apple 无法验证」提示，按[首次打开说明](mac/gui/README.md#首次打开时提示apple-无法验证)在「系统设置 → 隐私与安全性」放行即可。
2. 在引导界面点击 **「快速安装：基础三库（141 MB）」**（或直接下载含警台的 **完整四库 2.01 GB**）。
3. 选择音源（**Mac 麦克风**，或 **应用声音 → PS Remote Play**），点击 **「启动字幕服务」**，待状态变为运行中后点 **「打开字幕页」** 或用手机扫码观看。

> 完整图文步骤、外接采集卡与可选实时翻译配置请见 [mac/gui/README.md](mac/gui/README.md)。

### 方式二：Docker 版（Windows / Linux / Intel Mac）

1. 从 [GitHub Releases](https://github.com/raven1997s/gtavi-subtitles/releases/latest) 下载 `compose.yaml` 与对应 CPU 架构（`amd64` / `arm64`）的镜像包，放入同一目录并执行 `docker load -i <镜像包>`。
2. 在该目录运行 `docker compose up --no-build --pull never`，等待首次资源与语音模型准备完成。
3. 在本机浏览器打开终端打印的 `http://localhost:8765/input#...` 链接并点「开始收音」，再另开标签页访问 `http://localhost:8765/` 看字幕。

> 完整命令、基础三库起步（`SUBTITLE_POLICE=0`）与离线导入请见 [docker/README.md](docker/README.md)。

## 用 iPhone / iPad 当横屏副屏

1. 确保手机或平板与电脑连接在**同一个家庭局域网**下。
2. **连接字幕页**：
   - 使用 **GameSub LAN** 时，直接用相机扫描 Mac 窗口里的二维码（默认优先局域网 IPv4，也支持一键切换 `.local` 地址）。
   - 使用 **Docker** 时，在 Safari 输入 `http://<电脑局域网IP>:8765/`（例如 `http://192.168.1.20:8765/`）。
3. **副屏观看技巧**：
   - 将设备**横放**可获得更大的主字幕区；点击顶栏 **「显示」** 可调整字号、切换 **仅中文 / 中英双语** 与 **纯黑 OLED 模式**（暗室观影更护眼、降低烧屏风险）。
   - 点击顶栏 **「全屏」** 可进入沉浸视图；在 iPhone / iPad 上，也可通过 Safari 的 **「分享 → 添加到主屏幕」** 从桌面图标打开，获得无地址栏的全屏副屏体验。
   - 遇到电视与字幕略有延迟时，可在顶栏 **「同步」** 微调显示偏移（±2 秒）。

## 文档导航

| 文档 | 适用对象与内容 |
| --- | --- |
| [mac/gui/README.md](mac/gui/README.md) | **Mac 图形版完整指南**：安装、音源配置、库外翻译、首次打开放行与 DMG 构建公证 |
| [docker/README.md](docker/README.md) | **Docker 部署指南**：镜像导入、浏览器收音、环境变量速查、离线数据与源码构建 |
| [mac/README.md](mac/README.md) | **Mac 命令行指南**：终端启动、参数说明、警台 FFT 加速与自动化回归测试 |
| [DEV_GUIDE.md](DEV_GUIDE.md) | **开发者技术手册**：C++20 识别管线、二进制索引格式、Android App 构建与架构说明 |

## 开源协议与致谢

本项目自有代码采用 GNU GPL v3（`GPL-3.0-only`）。[查看许可证全文](LICENSE)

- 原版 Android 应用与 C++ 识别引擎来自 cuicui-V5。该上游仓库目前未公开声明代码许可证，相关代码的使用与再分发以权利人的授权为准。[Android 上游](https://github.com/cuicui-V5/gtavi-radio-zh-android)
- 声学指纹方案、指纹库与字幕资源源自 Veyra-LocalizationPlus。Veyra 自有代码采用 `GPL-3.0-only`，字幕与指纹数据的授权以对应资源发布方的声明为准。[Veyra-LocalizationPlus](https://github.com/liusihang/Veyra-LocalizationPlus) · [许可声明](https://github.com/liusihang/Veyra-LocalizationPlus/blob/main/NOTICE.md) · [第三方声明](https://github.com/liusihang/Veyra-LocalizationPlus/blob/main/THIRD_PARTY_NOTICES.md)
- 第三方组件沿用各自许可。FFmpeg 按构建配置适用 LGPL 或 GPL，KissFFT 采用 BSD-3-Clause，whisper.cpp 采用 MIT。

感谢 [LINUX DO](https://linux.do) 社区为开源项目提供交流空间。
