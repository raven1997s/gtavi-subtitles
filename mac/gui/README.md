# Mac 图形版指南（GameSub LAN）

适用于 **Apple Silicon（M 系列芯片）+ macOS 13 或更新版本**的 Mac（含 Mac mini）。你可以在左上角苹果菜单 →「关于本机」中确认芯片与系统版本。

---

## 1. 下载与安装应用

1. 下载最新安装包：[GameSub-LAN-macOS-arm64.dmg（lan-1.3.0）](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.3.0/GameSub-LAN-macOS-arm64.dmg)（也可在 [GitHub Releases](https://github.com/raven1997s/gtavi-subtitles/releases) 查看全部版本与校验文件）。
2. 双击打开 DMG，将 **GameSub LAN** 拖入「应用程序」文件夹，再从「应用程序」中启动。

> [!NOTE]
> 当前发行包采用临时签名（未经过 Apple Developer ID 公证），首次打开若提示「Apple 无法验证」，请按文末的[首次打开放行步骤](#首次打开时提示apple-无法验证)操作。

---

## 2. 安装字幕库

首次启动后，按需求选择以下任意一种方式准备字幕资源：

- **快速安装：基础三库（141 MB）**：包含电台节目、音乐歌词和路人 NPC 对话，下载快、适合先体验。之后可随时在「字幕资源」区点击 **「追加警台库（1.87 GB）」** 补齐警台播报。
- **下载完整四库（2.01 GB）**：一步安装全部四个库（含警用电台），请预留至少 **5 GiB** 可用磁盘空间用于下载与解包。
- **离线导入 / 复用目录**：已手动下载资源包时，可通过 **「导入 ZIP」** 或 **「使用已有文件夹…」** 直接挂载。

下载过程支持实时进度显示、断点续传，并自动沿用系统网络代理设置。

<p align="center">
  <img src="../docs/mac-console-setup.png" width="420" alt="GameSub LAN 首次资源安装界面参考">
  <br>
  <sub>首次资源安装界面参考（支持在线安装、导入 ZIP 与选择已有目录）</sub>
</p>

---

## 3. 选择声音来源

根据你的游玩与接线方式，在控制台顶部切换音源：

- **Mac 麦克风（电视外放 / 外接麦 / 采集卡）**
  - 电视外放时，把 Mac 或外接麦克风靠近电视或音箱；首次启动按系统提示授予麦克风权限。
  - 外接 USB 麦克风、声卡或采集卡时，可在窗口内的 **「麦克风设备」** 下拉菜单直接选择对应输入源（支持点击刷新重新扫描，也可沿用「系统默认麦克风」）。
  - 启动后可通过窗口上方的**实时输入音量条**确认是否正常收到游戏声音。
  - *提示：Mac 机身自带的 HDMI 口仅用于视频/音频输出；若要直接采集游戏主机的 HDMI 声音，需通过 USB 采集卡接入 Mac（参见 [Apple HDMI 端口说明](https://support.apple.com/zh-cn/108928)）。*
- **应用声音（推荐 Mac mini 配合 PS Remote Play）**
  1. 先在 PS5 启用「远程游玩」，用 Mac 上的 **PS Remote Play** 连上 PS5 并确认画面和声音正常（参见 [PlayStation 远程游玩说明](https://www.playstation.com/zh-hans-cn/support/games/playstation-remote-play-on-pc-and-mac/)）。
  2. 在 GameSub LAN 切到 **「应用声音」** → 点 **「选择应用…」** → 选中 **PS Remote Play**。
  3. 首次启动按系统提示授权「屏幕与系统音频录制」即可。游戏声音来自 Mac 上其他应用或播放器时，也用此入口选择对应应用。
- **录音文件（离线回放测试）**
  - 切到 **「录音文件」** → 选择本地音频或带音轨的视频文件，按实时节奏测试识别与字幕效果。

---

## 4. 启动服务与副屏观看

1. **启动字幕服务**：点击 **「启动字幕服务」**。
   - 已安装警台库时，默认启用警台 FFT 加速。
   - **库外人声本地听写**：默认通过常驻 `whisper-server`（Apple Silicon 启用 Metal GPU 加速）保持模型常驻内存以降低延迟。首次开启会自动下载约 60 MB 的多语言模型，也可以手动指定已有的 `whisper.cpp` GGML 模型；纯离线环境可关闭听写，仅运行四库识别。
   - **库外人声翻译（可选）**：如需将未收录的对白实时翻译为中文，可在控制台打开 **「库外人声翻译（可选）」**，填写 OpenAI 兼容接口地址（如本地 Ollama / LM Studio 或云端服务）、模型名与可选 API Key（API Key 仅驻留内存，退出应用即清除）。
2. **在本机观看**：状态显示 **「字幕服务运行中」** 后，点击 **「打开字幕页」**（若默认 `8765` 端口被占用，服务会自动顺延至可用端口并在窗口中显示实际地址）。
3. **在 iPhone / iPad 副屏观看**：
   - 确保手机/平板与 Mac 在同一家庭网络下，直接用相机扫描窗口中的**二维码**（默认优先局域网 IPv4 地址，支持一键切换 `.local` 备用地址），或在 Safari 中输入窗口显示的网址。
   - 网页顶栏提供 **「整轨」「听写」「显示」「同步」「全屏」** 工具：在「显示」里可调字号、切换 **仅中文 / 中英双语** 与 **纯黑 OLED 模式**（偏好自动保存）；弱网短暂断线会自动平滑重连。
   - 游玩期间请保持 GameSub LAN 与 Mac 处于运行状态。

<p align="center">
  <img src="../docs/mac-console-running.png" width="460" alt="字幕服务运行中的 Mac 窗口，显示连接二维码、字幕网址和打开字幕页按钮">
  <br>
  <sub>服务运行中界面参考（请以自己 Mac 上显示的二维码与网址为准）</sub>
</p>

---

## 5. 升级与本地数据位置

- **版本升级**：先停止服务并退出旧版 GameSub LAN，再将新版拖入「应用程序」覆盖即可；已安装的字幕库、语音模型和选项会自动保留。
- **数据目录**：资源默认保存在 `~/Library/Application Support/GameSub LAN/`；若使用「使用已有文件夹…」，应用会直接从你指定的目录读取。
- **离线说明**：识别与听写均在本地完成，仅在首次下载字幕库、语音模型，或手动启用云端翻译接口时需要网络。

---

## 首次打开时提示「Apple 无法验证」

由于当前版本采用临时签名，macOS 首次启动时会拦截未公证的应用。确认安装包来自本项目的 [GitHub Releases](https://github.com/raven1997s/gtavi-subtitles/releases) 后，按以下步骤放行：

1. 在弹窗中点击 **「完成」**（不要点移到废纸篓）。
2. 确保已将 **GameSub LAN** 拖入「应用程序」，在「应用程序」里双击运行一次。
3. 打开 **系统设置 → 隐私与安全性**，向下滚动找到 GameSub LAN 对应的拦截记录，点击 **「仍要打开」** 并按提示输入密码确认。
   - *注：该按钮通常只在最近一次尝试打开后约 1 小时内显示；受组织管理的 Mac 可能需要管理员协助（参见 [Apple 官方说明](https://support.apple.com/zh-cn/102445)）。*

如需核对安装包完整性，可在终端输入 `shasum -a 256 `（末尾保留空格），将 DMG 拖进终端后回车，与对应 Release 页面的 `SHA256SUMS.txt` 比对。

---

## 开发者：从源码重建 DMG

需要安装 **Xcode Command Line Tools**、**CMake** 和 **uv**，然后在仓库根目录执行：

```sh
./mac/package-dmg.sh
```

- 产物输出至 `dist/lan-<版本>/GameSub-LAN-macOS-<架构>.dmg`。
- 首次构建会自动下载并校验带 SHA-256 的 FFmpeg 8.0.1 与 whisper.cpp 1.9.6 源码，并使用 `uv` 管理的可重定位 Python 3.13.11 打包进 App（用户在目标机器上开箱即用）。
- 内置 FFmpeg 支持 AVFoundation 输入及 WAV / AIFF / MP3 / AAC / M4A / FLAC / Ogg / Opus / MOV / MP4 / Matroska 等常见封装和编码；`Resources/licenses` 随附媒体组件许可证、对应源码与构建脚本。

发布前可用以下命令检查 DMG 内的服务与签名：

```sh
python3 mac/gui/test_bundle.py "/Volumes/GameSub LAN/GameSub LAN.app"
```

追加 `--packs <四库目录> --model <模型路径> --known <已入库音频.wav> --unknown <库外人声.wav>` 可一并验证双路字幕识别。

### 正式签名与 Apple 公证

在安装有有效 **Developer ID Application** 证书的 Mac 上，先用 Xcode 的 `notarytool store-credentials` 将公证凭证写入钥匙串，再通过 `security find-identity -v -p codesigning` 获取证书 SHA-1 指纹，随后执行（参见 [Apple 公证文档](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)）：

```sh
GAMESUB_DEVELOPER_ID_SHA1='Developer ID Application 证书的 SHA-1 指纹' \
GAMESUB_NOTARY_PROFILE='已存储的 notarytool 配置名' \
./mac/package-dmg.sh
```

- 同时提供上述两个变量时，脚本会对内置组件、采集器、App 和 DMG 依次执行 Developer ID 签名、Hardened Runtime、时间戳、Apple 公证与票据附加校验；任一步骤失败会中止构建。
- 省略两个变量时，默认生成临时签名包并在镜像内附带首次打开说明。
