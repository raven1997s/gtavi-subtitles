# GTA VI 中英字幕副屏

一台电脑就能收音、识别并显示 GTA VI 字幕。也可以在 iPhone 或 iPad 上用 Safari 打开字幕页，横放在电视旁当副屏。

电台节目、歌曲、路人对话和警台播报匹配成功后，会显示中英字幕。遇到没收录的对白，电脑也能听写出原语言。

## 按你手上的设备选方案

- **Mac 有麦克风，电视能外放。** [方案一，用 Mac 麦克风收音](#方案一-mac-麦克风)。Mac mini 接了 USB 麦克风也可以选这条。
- **只有 Mac mini，手边没有麦克风。** [方案二，用 PS Remote Play 收 PS5 的声音](#方案二-ps-remote-play)。
- **没有 Mac，有能收音的 Windows 或 Linux 电脑。** [方案三，用 Docker](#方案三-docker)。有麦克风的 Intel Mac 也可以走这条。

前两种方案使用 Mac 图形版，需要 M 系列芯片和 macOS 13 或更新版本。在苹果菜单的「关于本机」可以查看。

## 方案一 Mac 麦克风

1. [安装 GameSub LAN 并下载字幕库](mac/gui/README.md)。
2. 在电视上玩游戏并打开外放。让 Mac 或外接麦克风靠近电视或音箱。
3. 在 GameSub LAN 选「Mac 麦克风」，点「启动字幕服务」，按提示允许使用麦克风。
4. 窗口显示「字幕服务运行中」后，点「打开字幕页」，在 Mac 上看字幕。

## 方案二 PS Remote Play

1. 在 PS5 打开「设定 → 系统 → 远程游玩」，启用远程游玩。
2. 给 Mac mini 接好显示器，用 USB 线把手柄连到 Mac。安装并打开 PS Remote Play，用 PS5 上的同一账号登录，选「PS5」连接。先确认串流窗口里有游戏画面和声音。 [PlayStation 下载和连接说明](https://www.playstation.com/zh-hans-cn/support/games/playstation-remote-play-on-pc-and-mac/)
3. [安装 GameSub LAN 并下载字幕库](mac/gui/README.md)。在 GameSub LAN 选「应用声音」→「选择应用…」→「PS Remote Play」。
4. 点「启动字幕服务」，首次按系统提示授权屏幕与系统音频录制。服务运行后点「打开字幕页」，就能把游戏和字幕窗口并排放。

## 方案三 Docker

1. 在带麦克风的电脑上[安装 Docker 并启动字幕服务](docker/README.md#下载并启动)。
2. 打开电视外放。在这台电脑的浏览器打开终端里以 `http://localhost:8765/input#` 开头的完整收音链接，点「开始收音」，允许浏览器使用麦克风。保持这个标签页打开。
3. 另开一个浏览器标签，打开 `http://localhost:8765/` 看字幕。

## 用 iPhone 或 iPad 当字幕副屏

手机或平板和电脑连到同一个家庭网络。用 GameSub LAN 时扫 Mac 窗口里的二维码。用 Docker 时在 Safari 打开电脑的局域网地址，例如 `http://192.168.1.20:8765/`，把示例 IP 换成自己电脑的 IP。 [Docker 局域网观看说明](docker/README.md#收音并观看字幕)

<img src="mac/docs/landscape-phone.png" width="660" alt="iPhone 横屏尺寸下，警台播报与中英字幕同时显示">

*警台参考录音的实际网页，按手机横屏尺寸显示。*

原版 Android 应用来自 [cuicui-V5](https://github.com/cuicui-V5/gtavi-radio-zh-android)，字幕和声音指纹资源来自 [liusihang 的 Veyra-LocalizationPlus](https://github.com/liusihang/Veyra-LocalizationPlus)。
