# In Verus Player

> 一个仍在开发中的模拟器，用于播放音游 [In Falsus](https://store.steampowered.com/app/3971950/In_Falsus/) 的社区谱面。

---

## 关于项目

本项目用于播放社区自制谱面，目前仍处于开发阶段。谱面可通过 [In Verus Editor](https://github.com/1111210/In-Verus-Editor) 制作与导出。

## 开始使用

### 下载发行包

1. 前往 [Releases](https://github.com/1111210/In-Verus-Player/releases) 页面。
2. 选择与你的操作系统对应的发行包并下载。
3. 解压下载的压缩包并运行可执行程序。
4. 打开由上述编辑器导出的任意 `.json` 谱面文件即可开始游戏。

### 练习模式

在开始界面勾选“练习模式”并选择合法谱面后，可拖动练习范围滑条的两个滑块选择起止时间，点击“试听”可试听所选音频片段；谱面没有可解析的音频路径或音频文件不存在时，试听不执行操作。练习模式只加载并播放开始时刻位于所选范围内的物件，开头的三秒预备与结束后的三秒等待、音频延迟、基本流速与倍速练习仍按当前设置生效。

### 测试谱面启动接口

播放器可由配套编辑器以只读清单直接启动测试谱面，不显示主界面，从清单起点前 1 秒谱面时间开始测试。启动命令为 `InVerusPlayer.exe -- --chart-test=<会话清单绝对路径>`；清单是 UTF-8 JSON，字段为协议版本 `protocol: 1`、标准谱面快照的绝对路径 `chart`、起点秒数 `start_sec` 和倍速 `rate`。启动成功时标准输出打印 `INFALSUS_CHART_TEST_READY 1`，失败时标准错误打印 `INFALSUS_CHART_TEST_ERROR 1 <错误码> <原因>` 并非零退出。

测试模式沿用分段练习的物件筛选、倍速、音频延迟、基本流速和鼠标灵敏度；倍速与起点取清单，其余来自播放器设置且不写回。测试谱面只由保留物件的末尾加现有 1.5 秒收尾决定结束时刻，到点立即退出并停止音频，不等待音频结束、不结算、不追加普通结算前的三秒等待；筛选后没有物件时走完 1 秒预备即退出。Esc 仍只暂停，测试暂停面板提供继续、重试与退出测试，继续保留三秒恢复倒计时。

### 设置保存位置

点击“设置”进入的独立设置界面中的音频延迟、基本流速、鼠标灵敏度会自动保存，和上次选择的谱面路径一起在下次启动时恢复。倍速练习与自动播放不写入设置文件，每次启动使用默认值。启动时若上次的谱面文件不存在，会清除该路径并提示重新选择；文件存在时在点击“开始游戏”后解析，解析失败会留在开始界面并提示。设置文件位于用户数据目录：

- Windows：`%APPDATA%\Godot\app_userdata\In Verus Player\settings.cfg`
- Linux：`~/.local/share/godot/app_userdata/In Verus Player/settings.cfg`

删除该文件即可恢复默认设置。

### 从源码构建

1. 克隆仓库：`git clone https://github.com/1111210/In-Verus-Player.git`
2. 下载 [Godot Engine 4.7](https://godotengine.org/download/)。
3. 打开 Godot 项目管理器，点击“导入”，选择克隆仓库中的 `project.godot` 文件。

## 分支声明

本项目派生自 [ZeroAd-06/AnteFalsus](https://github.com/ZeroAd-06/AnteFalsus)。原项目基于 MIT 许可证发布，版权归原作者所有，详见 `LICENSE`。

## 免责声明

这是一个非官方、非营利性的粉丝项目。

In Verus Player 与 lowiro 不存在隶属、认可或关联关系。

请支持官方开发者：[在 Steam 上购买 *In Falsus*](https://store.steampowered.com/app/3971950/In_Falsus/)。

## 许可证

本项目基于 MIT 许可证分发。更多信息见 `LICENSE`。
