# GTA VI 中英字幕副屏

玩 GTA VI 时，把 iPad 放在电视旁就能看字幕。电脑听游戏声音，iPhone 或 iPad 用 Safari 看，手机上不用装 App。

电台节目、歌曲、路人对话和警台播报匹配成功后，会显示中英字幕。遇到没收录的对白，电脑也能听写出原语言。

## 用 Mac 开始

适合 M 系列芯片的 Mac 或 Mac mini，系统需要 macOS 13 或更新版本。可以在苹果菜单的「关于本机」里查看。

1. **安装。** [下载 Mac 安装包](https://github.com/raven1997s/gtavi-subtitles/releases/download/lan-1.2.2/GameSub-LAN-macOS-arm64.dmg)，打开后把 **GameSub LAN** 拖进「应用程序」，再启动它。若看到「Apple 无法验证」，先确认下载来源，再按[首次打开说明](mac/gui/README.md)操作。
2. **下载字幕资源。** 点「下载四库」，等窗口显示「四库已就绪」。首次下载约 2 GB，安装时请预留 5 GB 空间。
3. **选游戏声音从哪来。** 电视外放就选「Mac 麦克风」，把麦克风靠近音箱（Mac mini 可接 USB 麦克风）。如果游戏声音来自 Mac 上的 PS Remote Play，选「应用声音」，再选 PS Remote Play。点「启动字幕服务」。
4. **在手机上看。** iPhone 或 iPad 连到和 Mac 相同的家庭网络，用相机扫描 Mac 窗口里的二维码打开字幕页，也可以在 Safari 输入窗口里的网址。保持 Mac 窗口打开，播放游戏。把手机或 iPad 横放在电视旁，识别到的中英字幕会显示在主阅读区。

<img src="mac/docs/landscape-phone.png" width="660" alt="iPhone 横屏尺寸下，警台播报与中英字幕同时显示">

*警台参考录音的实际网页，按手机横屏尺寸显示。*

## 用 Windows、Intel Mac 或 Linux 开始

先打开电脑上的 Docker，按指南下载两个文件，再复制两条命令启动。[Docker 安装指南](docker/README.md)

- **电脑负责收音。** 在运行 Docker 的电脑上，打开终端给出的完整收音链接，点「开始收音」并允许使用麦克风。保持这个页面打开。
- **手机负责显示。** 连到同一家庭网络，在 Safari 打开电脑的局域网地址。例如电脑的 IP 是 `192.168.1.20`，就打开 `http://192.168.1.20:8765/`。

原版 Android 应用来自 [cuicui-V5](https://github.com/cuicui-V5/gtavi-radio-zh-android)，字幕和声音指纹资源来自 [liusihang 的 Veyra-LocalizationPlus](https://github.com/liusihang/Veyra-LocalizationPlus)。
