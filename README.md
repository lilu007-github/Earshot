# Earshot

在 Mac 上实时把英语、日语、中文对话转成文字，并分清是谁在说话。思路参考 [Otter.ai](https://otter.ai)，但全部在本机运行，音频不上传。

- **实时出字**：边说边出灰色预览，每句话说完约 1 秒后定稿成黑字。
- **英语、日语、中文，或自动识别**：工具栏的地球按钮选语言；选"Automatic"时每句话自动判断语言，一次录音里混着说也行。每种语言的模型第一次用到时才下载。
- **翻译**：默认翻译成中文，也可以选英语或日语（"Translate Into"）。打开翻译开关，边说边出译文：灰字预览先给一个粗略的翻译，定稿后换成整段的准确翻译（苹果本机翻译，不联网）。
- **说中文，对方听英文**：会议中把你说的话翻译成英文（或日语、中文），用系统语音说进虚拟麦克风（BlackHole），Zoom 等软件把它当麦克风，对方就听到翻译。
- **悬浮字幕**：一个浮在最上层、不抢焦点的半透明字幕窗，看网页视频时不用切换窗口（有些网站一失去焦点就暂停视频）。
- **菜单栏和全局快捷键**：在任何程序里按 ⌃⌥E 开始/停止，⌃⌥S 显示/隐藏字幕，⌃⌥H 标记重点（都可以在设置里改）；菜单栏图标里可以切换语言、翻译、字幕。不用切回 Earshot，视频不会暂停。
- **导入文件**：把音频或视频文件（mp3、m4a、wav、mp4、mov……）拖进窗口或按 ⌘O，离线转写成一份以文件名命名的转写，同样区分说话人、自动识别语言、可翻译和摘要。
- **登录时打开**：设置里可以让 Earshot 开机后自动在后台运行，会议提醒随时可用。
- **会议提醒**：Zoom、Teams、FaceTime、腾讯会议、微信等开始用麦克风时，右上角弹出不抢焦点的小提示，一点就开始转写；会议结束时提示停止。
- **两路声音**：麦克风（面对面对话）和电脑播放的声音（Zoom、YouTube、手机外放等）可以同时转写。
- **区分说话人**：按声音特征自动标出 Speaker 1、Speaker 2……点名字可以改名。登记自己的声音后，你说的话每次都自动标成"我"。转写上方显示每个人说话时间的占比。
- **更准的定稿**：实时预览用苹果的语音识别，定稿用 NVIDIA Parakeet 重新识别。
- **摘要**：一键生成概述、要点、待办事项和生词，用翻译目标语言（默认中文），用 macOS 自带的本机大模型（需要开启 Apple Intelligence），不联网。
- **搜索**：在历史记录里搜原文、中文翻译、摘要和说话人，匹配处高亮。
- **导出**：存成 Markdown 笔记（含摘要、原文、译文）、SRT 或 WebVTT 字幕（原文、译文或双语）、纯文本。
- **回放**：录音时同时保存音频（每路每小时约 14 MB），点任意一段的时间戳就从那里播放，正在播放的段落会高亮；导入的文件直接播放原文件。
- **标记重点**：录音时在任何程序里按 ⌃⌥H，把刚说的那段标为重点（⭐）；可以只看重点，导出时也会标出。
- **编辑**：改正文字、把段落改给另一个说话人、合并说话人、删除段落、重命名转写。
- **中文界面**：界面跟随系统语言；菜单栏菜单的 "Interface Language" 可以只给 Earshot 选中文或英文。
- **问 AI**：在右侧面板就转写提问（"会议改到星期几？"），本机大模型只依据说过的内容回答，并注明时间。
- **自动保存**：每份转写自动存盘，左侧列出历史记录，可以继续录、在 Finder 中显示、删除。
- **精简模式**：一键隐藏 um、uh、"you you you" 这类重复（日语是 えーと、あのー 等），原文照样保留。

## 系统要求

- macOS 26（Tahoe）或更新，Apple Silicon
- Swift 6 工具链（Xcode 或 Command Line Tools 都行）
- 模型在第一次用到时下载，存在 `~/Library/Application Support/FluidAudio`：

  | 模型 | 大小 | 什么时候下载 |
  |---|---|---|
  | Sortformer（区分说话人，所有语言共用） | 约 250 MB | 第一次 Start |
  | Parakeet 英语 | 约 450 MB | 第一次用英语 |
  | Parakeet 日语 | 约 610 MB | 第一次用日语 |
  | SenseVoice（中文，以及自动识别语言） | 约 460 MB | 第一次用中文或"Automatic" |

  苹果的语音识别语言包和翻译语言包由系统下载和管理。翻译需要在"系统设置 → 通用 → 语言与地区 → 翻译语言"里下载对应语言（日语或英语）和"简体中文"。

## 构建与运行

```sh
./scripts/setup-signing.sh  # 只需运行一次：创建本地签名证书
./scripts/build.sh          # 生成 build/Earshot.app
open build/Earshot.app
```

第一次 Start 时 macOS 会要两项权限：**麦克风**和**系统音频录制**。`setup-signing.sh` 会建一个只给 Earshot 用的自签名证书（放在单独的钥匙串 `~/Library/Keychains/earshot-signing.keychain-db` 里），之后每次构建都用它签名，macOS 就会一直记住授权。没运行过这个脚本时，`build.sh` 会退回临时签名，每次重新构建都可能要重新授权。

## 使用

| 操作 | 说明 |
|---|---|
| Start / Stop（空格键；任何程序里 ⌃⌥E） | 开始或停止转写 |
| 帮助 → Welcome to Earshot | 再次打开首次启动时的欢迎页 |
| 帮助 → Export Diagnostics… | 导出诊断报告（版本、设置、设备、模型和本次运行的日志，不含转写内容），遇到问题时发给开发者 |
| 设置（⌘,） | 通用、音频、说给会议听、字幕、模型与存储（查看并删除已下载的模型、查看转写和录音占用的空间） |
| 菜单栏 Earshot 图标 | 开始/停止、语言、翻译、字幕、打开主窗口；录音时图标变成实心 |
| 🌐 语言 | Automatic（每句自动判断，状态栏显示检测到的语言）、English、日本語、中文；录音时不能切换 |
| 🎤 / 🔊 开关 | 选择转写麦克风、电脑声音，或两者都要；麦克风菜单里可以选用哪个麦克风，电脑声音菜单里可以只录某一个程序（如只录 Zoom，避开音乐和通知音） |
| 魔棒（Clean） | 切换原文 / 精简版 |
| 翻译按钮、"Translate Into" | 在每段下面显示翻译；选择翻译成中文、英语或日语 |
| 字幕按钮（任何程序里 ⌃⌥S） | 打开或关闭悬浮字幕窗；鼠标移上去可以调字号、只看中文、关闭；拖动可以移动，拖边缘可以改大小 |
| 导出按钮 | Markdown 笔记，或 SRT 字幕（原文 / 中文 / 双语）。字幕时间从开始录音算起，要配回视频，开始录音时视频要正好从头播放 |
| Speak to Meeting 菜单 | 打开 "Speak My Words Translated"，选对方听到的语言、语音、输出设备（默认 BlackHole），可选同时送出自己的原声。需要先安装 BlackHole（`brew install blackhole-2ch`）并重启 Mac，再在 Zoom 里把麦克风选成 BlackHole |
| 段落时间戳 ▶ | 从这里播放原声；底部播放条可暂停、快退快进 5 秒、拖动、调 1×–2× 速度 |
| 导入按钮 / ⌘O / 拖文件进窗口 | 转写音频或视频文件；状态栏显示进度，可以取消 |
| 提问面板 | 就当前转写提问，回答会保存在转写里 |
| ✨ Summarize | 生成中文摘要，显示在转写最上面；有新内容后可以重新生成 |
| Copy | 复制当前看到的版本（打开翻译时连同中文一起复制） |
| 点说话人名字 | 改名，比如改成"ChatGPT"；右键可以合并到另一个说话人 |
| 右键段落 | 标记重点、编辑文字（翻译会重新生成）、改说话人或新建说话人、复制、删除 |
| ⭐ 只看重点 | 只显示标为重点的段落（录音时在任何程序里按 ⌃⌥H 标记刚说的那段） |
| 麦克风菜单 → Set Up My Voice… | 照着念一段话（约 12 秒）登记你的声音；之后麦克风里你说的话自动标成你的名字（默认"我"）。样本只存在本机，可以随时删除 |
| 左侧列表 | 历史转写；新建按钮开一份新的；右键可重命名、在 Finder 中显示或删除 |
| 左侧搜索框 | 搜所有转写的原文、中文、摘要、说话人；列表显示匹配次数和片段，打开后高亮并跳到第一处 |

不戴耳机也可以：外放时麦克风会把扬声器的声音再录一遍，Earshot 会认出这些重复（"Remove Speaker Echo"，默认打开），只保留麦克风真正听到的人声。做跟读练习时要关掉它，否则你跟读的句子会被当成回声删掉。

戴 AirPods 等蓝牙耳机也没问题：电脑声音在送到耳机之前就被抓取，录音中途戴上或摘下耳机会自动重连。麦克风默认用 Mac 自带的（"Automatic"），因为蓝牙耳机的麦克风一启用，耳机就会切到通话模式，声音变闷。要换麦克风，点工具栏麦克风按钮旁边的小箭头，或者在菜单栏菜单的 Microphone 里选。

转写文件是 JSON，存在 `~/Library/Application Support/Earshot/Transcripts/`，录音在同一目录的 `Audio/<转写 ID>/` 下。不想保存录音，可以在菜单栏菜单里关掉 "Save Audio for Playback"。

## 测试

```sh
./scripts/test.sh                # 单元测试，不到 1 秒
./scripts/test.sh --integration  # 加上完整流程的集成测试，约 40 秒
```

集成测试用 `Tests/EarshotTests/Fixtures/` 里的两段对话（系统 `say` 合成，英语和日语各一段，都是一男一女）跑一遍真实模型，检查关键句子都识别出来、两个人分对了。

## 项目结构

```
Sources/Earshot/
  EarshotApp.swift, ContentView.swift   界面
  TranscriptStore.swift                 界面状态，开始/停止，接收定稿结果
  TranscriptionLanguage.swift           支持的语言及各自的模型
  SpeechRecognizers.swift               定稿识别：Parakeet、SenseVoice、自动识别语言
  Transcript.swift                      数据模型（会话、说话人、段落）
  SessionLibrary.swift                  转写的保存与读取
  MicrophoneCapture.swift               麦克风
  SystemAudioCapture.swift              电脑声音（Core Audio process tap）
  SourcePipeline.swift                  每路声音的处理流程
  LiveTranscriber.swift                 苹果 SpeechAnalyzer，实时预览
  SpeakerTracker.swift                  Sortformer 区分说话人
  SentenceAligner.swift                 定稿逻辑（纯函数，便于测试）
  TextCleaner.swift                     精简模式
  Translator.swift                      翻译成中文（苹果 Translation 框架）
  SubtitlePanel.swift                   悬浮字幕窗
  Summarizer.swift                      中文摘要（苹果本机大模型）
  TranscriptQA.swift, ChatView.swift    问 AI
  SettingsView.swift, Storage.swift     设置窗口、模型与存储管理
  MeetingDetector.swift                 检测会议开始和结束
  TranscriptExporter.swift              导出 Markdown 和 SRT
  TranscriptSearch.swift                搜索与高亮
  MenuBarMenu.swift, GlobalHotKey.swift 菜单栏菜单、全局快捷键
  VoiceProfile.swift, VoiceSetupView.swift  登记"我"的声音
  SpeechOutput.swift                    说给会议听：合成语音送进 BlackHole
  FileTranscriber.swift                 导入音频、视频文件转写
  AudioRecorder.swift, PlaybackController.swift  保存录音、回放
  PCMConverter.swift                    音频格式转换
Tests/EarshotTests/                     Swift Testing 测试
scripts/                                build.sh、test.sh、setup-signing.sh、make-icon.swift（生成图标）
docs/                                   设计文档、开发记录
```

## 文档

- [设计文档](docs/DESIGN.md)：整体架构、每个技术选择的理由、已知限制
- [开发记录：走过的弯路](docs/LESSONS.md)：试过但放弃的方案，以及踩过的坑
- [更新日志](CHANGELOG.md)：每个版本新增了什么
- [Backlog](docs/BACKLOG.md)：还没做的事（跨平台、用 Claude 润色翻译、认出所有常见的人）
- [CLAUDE.md](CLAUDE.md)：项目规则（每个功能都要有测试、一个功能一个提交、提交后推送）

## 致谢

- [FluidAudio](https://github.com/FluidInference/FluidAudio)（Apache 2.0）：把 Parakeet 和 Sortformer 转成 Core ML 模型，提供 Swift 接口
- NVIDIA [Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) 和 [Sortformer](https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2)
- Apple [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer)
