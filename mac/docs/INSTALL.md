# 安装 Earshot

**中文** | [English](INSTALL.en.md)

## 系统要求

- macOS 26（Tahoe）或更新，Apple 芯片（M1 及以后）。
- 磁盘空间：程序很小，但模型在第一次用到时下载，按用到的语言约 0.7–2.5 GB。

## 安装

Earshot 和 Hibiki 是两个安装包，用哪个装哪个，也可以都装：**Earshot** 是完整版（会议记录、翻译、说给会议听）；**Hibiki（同声字幕）** 是看视频加字幕的简易版。

1. 双击打开 `Earshot-<版本>.dmg` 或 `Hibiki-<版本>.dmg`。
2. 把里面的程序拖到旁边的 **Applications（应用程序）** 文件夹。
3. 推出 DMG（在访达侧边栏点它旁边的推出按钮）。

## 第一次打开

这个版本没有经过苹果公证，第一次打开时 macOS 会提示"无法验证开发者"或"Apple 无法检查其是否包含恶意软件"。允许一次就行，以后正常打开（下面以 Earshot 为例，Hibiki 一样）：

1. 在"应用程序"里双击 Earshot，出现提示时点"完成"（不要点"移到废纸篓"）。
2. 打开"系统设置 → 隐私与安全性"，往下翻到"安全性"，在 Earshot 那一行点"仍要打开"，输入电脑密码。
3. 再双击 Earshot，点"打开"。

也可以在"终端"里运行一行命令代替上面三步（装的是 Hibiki 就把 Earshot 换成 Hibiki）：

```sh
xattr -dr com.apple.quarantine /Applications/Earshot.app
```

## 权限

第一次打开 Earshot 时会出现设置向导，一步步带你选常用语言、允许权限、下载翻译语言包和模型（以后在“帮助 → 设置向导”里还能再打开）。权限也可以等第一次开始录音时再给，macOS 会要两项，都点允许：

- **麦克风**：听你说话。
- **系统音频录制**：听电脑里播放的声音（会议、电话、视频里的对方）。

不小心点了拒绝，可以在"系统设置 → 隐私与安全性"的"麦克风"和"屏幕与系统音频录制"里打开。

## 模型下载

第一次用到某个功能时自动下载对应的模型，期间界面会显示进度，需要联网；下载完以后可以离线使用。在中国大陆会自动从国内镜像 hf-mirror.com 下载，一个来源失败时自动换另一个，也可以在"设置 → 模型与存储 → 模型下载来源"里手动选：

- 第一次录音：区分说话人的模型约 250 MB，加上所用语言的识别模型约 450–610 MB。
- 第一次用"说给会议听"：自然语音约 700 MB。

Earshot 和 Hibiki 共用同一份模型，两个都装也只下载一次。翻译用的是 macOS 自带的翻译，需要在"系统设置 → 通用 → 语言与地区 → 翻译语言"里下载中文和英文等语言。

## 说给会议听（可选，只有 Earshot）

想让通话或会议里的对方听到你的话的翻译，需要另外装一个免费的虚拟麦克风 BlackHole：

1. 安装：在 Earshot 的"说给会议听"菜单里点"安装 BlackHole（说给会议听需要）…"，Earshot 下载官方安装包（先从 Earshot 的发布页，国内不用翻墙；不行再从开发者官网）并直接安装，你只需要在 macOS 弹出的密码框里输一次电脑密码，装完马上能用。设置向导里也有这一步。也可以自己运行 `brew install blackhole-2ch`，或从 https://existential.audio/blackhole/ 下载 2ch 版本。
2. 极少数情况下装完在设备列表里还看不到 BlackHole，**重启 Mac**。
3. 在 Earshot 菜单栏图标的"说给会议听"里打开"翻译并说出我的话"；会议软件里把麦克风选成 BlackHole，或者打开"设为系统麦克风"。

## 卸载

1. 把"应用程序"里的 Earshot 或 Hibiki 拖到废纸篓。
2. 想连数据一起删，再删除这几个文件夹（模型是两个程序共用的，两个都不用了再删）：
   - Earshot 的转写和录音：`~/Library/Application Support/Earshot`
   - Hibiki 的转写：`~/Library/Application Support/Earshot Subtitles`
   - 识别模型：`~/Library/Application Support/FluidAudio`
   - 自然语音：`~/.cache/fluidaudio`
