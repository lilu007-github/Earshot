# Backlog

**中文** | [English](BACKLOG.en.md)

还没做、但想做的事。做之前先在这里更新状态和结论。

## 第二轮代码 review 剩下的事（2026-10-08）

四个子代理分模块只找 bug 的那轮 review（开发记录第 43 条）找出的问题里，局部能改的 33 个提交已经修完；下面是改动大或需要产品决定的，按值得做的顺序。

**需要产品决定**

1. （已做，2026-10-15：默认关闭的"允许链接控制录音"开关，被拦时状态栏提示，note 最多 1000 字）**`earshot://` 链接任何网页都能触发**：`earshot://start` 开麦并抓系统声音，`earshot://stop` 打断正在进行的会议转写，`earshot://note?text=…` 往笔记里塞字，浏览器"始终允许"一次后都是静默的。候选做法：一个默认关闭的"允许链接控制录音"开关；或者 start/stop 弹一个不抢焦点的确认条（复用 `SubtitlePanel`）；`note` 限制长度。做哪个取决于 Shortcuts / Raycast 用户要不要零确认。
2. （已做，2026-10-21：关掉执行命令、插件、操作电脑、网页搜索、MCP 等全部能"动手"的功能，暗号文件实测读不到，见设计文档"用订阅代替 API key"）**Codex 后端的沙盒**：`--sandbox read-only` 仍能执行命令、读整个磁盘，转写文字进提示就是注入通道（设计文档已写明）。要真正收紧得研究 Codex 的配置能不能关掉命令执行，或者商业版只保留 API 密钥（见"商业化必须做的事"第 4 条）。

**结构性重构（每个都值得单独一个提交系列）**

3. （已做，2026-10-19：`TranscriptSession.append`，`SessionAppendTests`）**段落分组和说话人编号搬进 `TranscriptSession`**：`TranscriptStore+Recording.add`（分组、编号、isMe、回声保留）是 CLAUDE.md 说该放纯类型里的"转写逻辑"，只能靠驱动整个 store 测；编号重复那个 bug 就源于规则存了两份。目标是一个 `TranscriptSession.append(piece:from:run:)` 加纯函数测试。
4. （已做：2026-10-19 两条"翻译、等上一句、说"的链合成 `SpeechQueue`，整体取消、每句 30 秒超时；2026-10-20 `Speaking` 加上 `stop()` 和声音设置，只留 `speaker`、`listener` 两个变量，去掉 `speechOutput`、`listenerOutput`）**`Speaking` 补完整生命周期**：现在只有 `speak` 和播完回调，停止、取消散在 `SpeechOutput` 和 store 里，所以 `speaker/speechOutput`、`listener/listenerOutput` 两对并存，测试注入的 fake 绕过了出 bug 的那一层。`speak(_:from:noting:)` 和 `readAloud` 是同一条"翻译、等上一句、说"的链写了两遍。抽成一个可测的有序队列（链 + 取消 + 每句超时）。
5. （已做，2026-10-19：暂停、静音监控、录音清理和 `allSessions` 搬进 `+Recording`，检查更新单独成 `+Updates`；`run` 改成读 `session.runs`；三处 `allSessions` 合成一个；`isSavingAudio` 和 `savesAudioThisRun` 其实不重复，一个是"真的在写录音文件"，一个是"要不要试"，写进了注释）**`TranscriptStore` 扩展按职责重切**：`+AI.swift` 里放着静音监控和录音清理、`+Voices.swift` 里放着暂停、`+Editing.swift` 里放着检查更新、`TranscriptStore.swift` 里有空的 `MARK`；`run` 与 `session.runs`、`isSavingAudio` 与 `savesAudioThisRun` 重复；`allSessions`（打开的转写替换进库）在三处各写了一遍。
6. （已做，2026-10-19：`StatusLine.make`，`StatusLineTests` 测顺序；控件里语言选项、自动识别勾选、麦克风选择早已是共用视图，剩下写了五遍的"翻译成"选择器合成 `TranslationTargetPicker`）**状态栏优先级抽成纯类型**：`ContentView.statusBar` 的十几路 `switch` 决定哪条消息优先，没法测；一个 `StatusLine.make(store 状态…)` 就能测顺序。语言/翻译/麦克风控件在工具栏、菜单栏、设置、设置助手里声明了四遍，也可以合并。

**小的**

7. （已做，2026-10-19：换源后设置页用橙色字说明这次运行在用哪个；说明里写明按系统地区判断）模型下载源自动换源后（`ModelLibrary.withFallback` 改了全局 `ModelRegistry.baseURL`），设置页仍显示用户原来选的来源；"中国大陆"按系统地区判断，不按位置。至少在设置说明里写一句。
8. （已做，2026-10-19：查实 `terminate()` 本来就结束整个进程组；补上 5 秒后对整组 SIGKILL、超时提示写明秒数）`CommandLineCompleter` 超时只 `terminate()` 直接子进程；Codex 的 npm 启动器会再起一个原生子进程占着 stdout 管道，`readDataToEndOfFile` 可能等过超时。应当终止整个进程组，超时错误里写明是超时。
9. （已做，2026-10-15：宽松读取、原文件备份、打不开的列在状态栏、格式版本，见设计文档"读不出的转写不会消失"）旧转写文件解析失败时静默消失（`SessionLibrary.load` 用 `try?`），也没有 schema 版本号；嵌套类型（摘要、教练反馈、章节）再加任何必填字段，所有带摘要的老文件都会不见。至少记日志并保留文件，最好加版本号和一条"读老 JSON"的测试。
10. （已做，2026-10-15：BlackHole 套件单独跑，计时检查在集成测试里放宽 `TestLoad.factor` 倍，润色按同一测试里的短句定上限，摘要内容检查多试一次；整轮集成测试连续两次全过）**集成测试在负载下脆弱**：BlackHole 套件和管线套件一起跑会争抢模型超时，`OnDevicePolisherIntegrationTests` 的 5 秒上限在整轮里变成 25 秒；单独跑都过。单元测试里也有：`LongTranscriptPerformanceTests`（50 毫秒、100 毫秒的上限）机器忙时跑到 0.24–0.28 秒，`AudioDeviceObserverTests` 的合并计时也偶尔失败，单独重跑都过。2026-10-12 整轮集成测试里又见到 `WaitTests.givesUpOnATaskThatNeverEnds`（2 秒上限跑到 5 秒）和 `OnDeviceSummarizerIntegrationTests`（摘要漏了"周三"），单独跑也都过。`test.sh --integration` 应当把这几个套件串行，或者把时间断言换成"相对基线"。
11. **对方传回的回声（`farEndCopy`）还要看实测再调**：日志里记了每次两路对上的时间差。(a) 删掉已写进转写的电脑声音段落代价大（判断错了就是删了对方的话），如果时间差常落在 0.15 秒附近，删段落时要求更大的余量，比不写新来的一句更谨慎。(b)（已做，2026-10-20：`SentenceStarts` 按对上的那句计时；`farEndCopy` 按电脑声音段落第一句计时）比对用的是段落的 `lastUpdate`（最后一句的开始），多句段落里前面某句被传回来时时间差算错，应改成用匹配到的那句自己的开始时间。(c)（已做，2026-10-15）电脑声音那份先定稿时已经排进"把对方的话念给我听"，删段落时应同时取消这次朗读，否则开着朗读的人会先听到自己的话被翻译回来。
12. （已做，2026-10-19：读写放到 GCD 线程，计时改用 GCD 定时器）**线程池被占满时，`CommandLineCompleter` 会出错**（2026-10-19 集成测试发现）：给 Claude Code 写标准输入的是一个 `Task.detached`，测试进程开头卡住 9–14 秒时它排不上队，Claude Code 等不到输入就报"Input must be provided either through stdin…"；超时用的 `Task.sleep` 也会醒得太晚（`SpeechQueue` 已经改用 GCD 定时器）。两处都改成 GCD 或独立线程，一个小提交。
13. **预览功能，验证后再放出来**：藏在 `TranscriptStore.previewFeatures` 后面，`defaults write com.luli.Earshot previewFeatures -bool YES` 打开。(a)（2026-10-19 藏起）"润色我说的英语"：本机模型改写会议里要说的话，改错一句比说得不地道严重，提示词曾把问句改成答应；要在真实通话里试过再放出。(b)（2026-10-19 藏起）口语教练：要本机模型返回 JSON 再解析，小模型常常格式不对，用户只看到"unreadable answer"，而且离实时翻译的主线远；本机解析稳了或有 AI 后端的用户要它时再放出。

## 跨平台

现在的 Earshot 几乎每一层都依赖苹果的技术：SwiftUI / AppKit（界面）、Core Audio process tap（抓电脑声音）、SpeechAnalyzer（灰字预览）、Translation（翻译）、Foundation Models（摘要），以及只支持苹果平台的 FluidAudio（Parakeet、SenseVoice、Sortformer 的 Core ML 版本）。

| 平台 | 可行性 | 能复用的 | 主要限制 |
|---|---|---|---|
| iPhone / iPad | 最容易 | 大部分非界面代码：`SentenceAligner`、`TextCleaner`、`Transcript`、`TranscriptSearch`、`TranscriptExporter`、`Summarizer`、`Translator`、`SessionLibrary`、`SourcePipeline`；FluidAudio、SpeechAnalyzer、Translation、Foundation Models 在 iOS 26 上都有 | iOS 不允许录别的 App 的声音，只能用麦克风，适合面对面对话；字幕没法浮在别的 App 上（只能用画中画变通）；后台运行和内存（模型约 0.7–1.3 GB）有限制 |
| Windows | 基本重写 | 设计、测试思路、文档、测试音频 | 抓系统声音用 WASAPI loopback；识别和区分说话人用 sherpa-onnx（也能跑 Parakeet、SenseVoice 的 ONNX 版）；翻译用本地模型（NLLB / Opus-MT）或云端；界面用 WinUI、Tauri 或 Flutter |
| Android | 基本重写 | 同 Windows | Kotlin；可以录其他 App 的声音（Android 10+ 的 AudioPlaybackCapture），但只限允许被录的 App；识别同样可用 sherpa-onnx |

**建议**

1. 想上手机，先做 iPhone 版：主打面对面对话（麦克风）和查看、搜索历史转写。把可复用的代码拆成一个共享的 Swift 包，Mac 和 iPhone 各自只写界面和音频采集。
2. Windows / Android 需要的话，重新设计一个跨平台核心（例如 Rust 或 C++ + sherpa-onnx），界面各平台各写或用跨平台框架。工作量以月计。

**还需要决定**：先做哪个平台，主要用在什么场景（看视频、开会、面对面聊天）。

### iPhone 版：怎么装到手机上（2026-10-01 讨论，以后再做）

不需要上架 App Store 也能自己用：

| 方式 | 费用 | 有效期 | 限制 |
|---|---|---|---|
| Xcode 直接安装（免费 Apple ID） | 免费 | 7 天，过期后连 Mac 重装 | 不能用 iCloud 同步等功能 |
| 付费开发者账号 | 每年 99 美元 | 1 年 | 可以 iCloud 同步 Mac 和 iPhone 的转写；可以用 TestFlight 发给别人测试（不公开上架，每个测试版 90 天） |
| App Store 上架 | 同上 | — | 只有给陌生人下载才需要 |

前提：要装完整的 Xcode（现在只有 Command Line Tools，编不了 iPhone 版），并在 Xcode 里登录 Apple ID；iPhone 要打开"开发者模式"。

计划：先用免费方式做自己用的版本，主打面对面对话（iPhone 只能录麦克风）和查看转写；把能共用的代码拆成共享的 Swift 包。用下来有价值再考虑付费账号和 iCloud 同步。

## 向 AudioScript 借鉴的（2026-10-29）

来源：[AudioScript 声稿](https://github.com/niyongsheng/AudioScript)（niyongsheng，MIT 许可，v0.4.0，2026-10-29 仍在更新）。Tauri 2 + React + Rust，一套代码出 macOS 14.2+、Windows 10+、Ubuntu，只做一件事：监听电脑声音，悬浮窗出"原文 + 译文"双语字幕，定位和 Hibiki 重合。识别用 sherpa-onnx 的流式 Zipformer（中英，58 MB 内置）、可选 Qwen3-ASR 0.6B（多语言、离线、句末出字）、macOS 26 上的 SpeechAnalyzer；翻译用 CTranslate2 跑 Opus-MT（中英互译，内置）、可选 NLLB-200（CC-BY-NC，不能商用）、macOS 26 的系统翻译；采集用 Rust 的 flexaudio 库（Mac 是 Core Audio process tap，Windows 是 WASAPI loopback）。约 1.5 万行 Rust 加 1 万行 TypeScript，只有 Rust 单元测试。没有说话人、历史、搜索、摘要、导入、回放、说给会议听，段落只在内存里、只能导出 Markdown；界面 8 种语言；Aptabase 匿名统计默认开；GitHub Actions 出三个平台的安装包和自动更新。功能上 Earshot 全面得多，它的长处在跨平台和悬浮窗的打磨。下面按价值排序，括号里是它仓库里的位置。

1. **Windows 版的现成参考**。"跨平台"一节第 2 条设想的 Rust + sherpa-onnx 核心，它已经跑起来：flexaudio 做 WASAPI 回环采集并排除自己的声音（`src-tauri/src/audio/mod.rs`）；Zipformer 流式识别加三条端点规则（`src-tauri/src/asr/streaming.rs`；它的 SPEC §4.1 提醒 Rust 侧 `OnlineRecognizerConfig` 三条规则默认值是 0，必须显式赋值，否则"能出字但永不切分"，看起来像成功）；CTranslate2 跑 Opus-MT（`src-tauri/src/translate/local_nmt.rs`）；Tauri 透明悬浮窗。它的 CLAUDE.md 记了 Windows 专属的坑：CTranslate2 / MKL 初始化之后再新建线程会卡在加载器锁，所以所有线程启动时预建，翻译模型启动时预热一次。等 `windows/` 合并进来时对照它的选型和这些坑；MIT 许可，代码可以直接借。
2. （已做，2026-10-29：`SilentCaptureDetector`，见设计文档"抓电脑声音"）**"录到的是静音"的诊断**。每 5 秒算一次 RMS，低于 1e-4 记警告，只在静音状态变化时通知界面（`src-tauri/src/session.rs`）；检测系统音频权限时先问系统"有没有程序在出声"，再采 5.5 秒，分出"被拒绝 / 在出声却录到静音（多半是权限）/ 本来就没声音 / 无法判断"四种结论（`src-tauri/src/permission/mod.rs` 的 `classify_system_audio`），首次创建 tap 弹出授权窗吃掉采样时自动重测一次。Earshot 有音量条和"没人说话自动停止"，但没有明确告诉用户"电脑在出声、Earshot 却收不到，去查权限"。放进首次设置向导和状态栏。
3. （已做，2026-10-29：`subtitlesLocked`，见设计文档"悬浮字幕窗"）**字幕窗的锁定穿透模式**。"编辑 / 锁定"两态，锁定后点击穿透到下面的视频，托盘和全局快捷键都能切回（`src-tauri/src/overlay/mod.rs`，SPEC §8）。Earshot 的字幕盖在播放器控制条上时会挡住点击；加一个"锁定"开关，⌃⌥S 已经是全局键。
4. （已做，2026-10-29：`LanguageMismatch`，只覆盖 SenseVoice 读的语言，见设计文档“多语言”）**语言不匹配提醒**。它有"选的语言和听到的对不上"事件（`transcript://language-mismatch`）。Earshot 默认 Automatic 所以问题小，但手动选了"中文"去听英语时，SenseVoice 的语言判断已经能发现，提示一句就行。
5. （2026-10-29 部分：Windows 版没有用 Qwen3，而是用 sherpa-onnx 的 SenseVoiceSmall 做第二遍识别，实测中、英、日、韩、粤都成句，见 windows/docs/DESIGN.md；Qwen3-ASR 的对比没做）**Qwen3-ASR 作为多语言离线识别的候选**。Apache-2.0，972 MB，sherpa-onnx 支持，Silero VAD 切句、只出定稿（`src-tauri/src/asr/offline.rs`）。Windows 版没有 Parakeet 时可以用它；"云端识别"一节做对比测试时一起比。NLLB-200 是非商业许可，不用。
6. （已做，2026-10-29：日文界面，机器初译待校对；`LocalizationTests` 现在检查每种语言）**界面多加几种语言**。Hibiki 的用户可能是日语、韩语母语者，加一份日语 Localizable.strings 不难。
7. （已做，2026-10-29：`ModelCatalog`，用 Swift 常量而不是 JSON，测试核对许可声明和 README）**机器可读的模型清单**（`src-tauri/assets/model-catalog.json`）：每个模型的下载地址、sha256、大小、许可和是否要署名写在一个 JSON 里，设置页和许可声明从它生成。Earshot 的 ThirdPartyNotices.txt 是手写的，新加模型容易漏。

**不借鉴的**：Tauri 悬浮窗为了盖住别人的全屏不得不换类成 NSPanel 并用私有 API，Earshot 是原生 NSPanel 加 fullScreenAuxiliary，早就做到了；它只翻译定稿不翻译预览，Earshot 的灰字实时翻译体验更好；匿名统计和 Earshot 的全本机立场相悖。

## 热词增强（让模型直接认对自定义词汇）

现在的"自定义词汇"是定稿后的文字替换：只能改正已知的错法（"lou lee" → "Lu Li"），改不了没见过的错法。FluidAudio 有 `VocabularyBoostingSession`：用一个单独的 CTC 模型（parakeet-ctc-110m，约 100 MB）在音频里找词表里的词，再重新打分改写 Parakeet 的结果。

没做的原因：
- 改写后只有文字，没有逐词时间；而 Earshot 要靠逐词时间把一个窗口分给两个说话人。需要只在单人窗口里用，或者自己把新文字对齐回旧的时间。
- 只支持英语（CTC 模型是英语的），日语、中文用不上。
- 要多下载一个模型，还要准备带人名的测试音频来证明确实变准了。

苹果 SpeechAnalyzer 的 `contextualStrings` 只影响灰字预览，定稿用的是 Parakeet，价值不大。


**2026-10-08 实测，决定不做**：在朋友的印度口音会议上，默认设置把 "Okay." 等普通词大量改成 Qualcomm（1 次变 32 次），收紧设置后又基本不改（只多对一处）。详见开发记录第 42 条。改用"右键一段 → 总是改正一个词"把常见错法加进自定义词汇。
## 市场调研与是否推向市场（2026-10-01）

起因：本来想用 [Subtitle Nexus](https://subtitlenexus.com/)，但太贵，于是自己做了 Earshot，发现实时翻译效果不错。调研结论：**单做"实时翻译字幕"已是红海且很便宜，不适合作为主卖点；Earshot 的差异在"本地版 Otter + 翻译 + 学语言"的组合，可以低成本试水，但不指望赚大钱。**

**Subtitle Nexus 卖的是另一种东西**：给视频文件生成 SRT 字幕（也有配套播放器 Nexus MPV）。按 token 收费：36 个 32 美元起，最多 704 个 512 美元；最好的模型 sakura 只支持日语，每次 10 个 token，约 9 美元一次，超长还要 2 倍（[价格](https://subtitlenexus.com/products/tokens/)、[模型](https://subtitlenexus.com/ai/models/)）。说明"高质量日语视频翻译"有人愿意付钱。

**Mac 实时翻译字幕的竞品**（macOS 26 开放语音、翻译、本机大模型接口后，做这类 App 很容易）：

| 产品 | 做法 | 价格 |
|---|---|---|
| [Transcrybe](https://apps.apple.com/us/app/transcrybe-live-translation/id6670778781?mt=12) | 本地，Whisper + Parakeet + 苹果翻译 | 2.99 美元/月，或买断 74.99 美元 |
| [Wakaru](https://apps.apple.com/us/app/wakaru/id6450072065) | 本地，macOS 26 接口 | 每天 1 小时免费，买断解锁 |
| [Tingdong](https://tingdong.app/) | 云端，60 多种语言 | 4.99 美元/月 |
| [Seagull](https://getseagull.com/blog/live-subtitles-for-mac/)、Caption Captain、Live Subtitles 等 | 各种 | 多为几美元订阅 |
| [v2s](https://github.com/ruanyf/weekly/issues/9386)、[Mimi](https://mimi.yuxino.cn/)、[Subtitles](https://github.com/daformat/subtitles) | 开源 | 免费 |

另有平台自带的免费功能：macOS 26 的 FaceTime、电话、信息自带实时翻译，系统实时字幕支持 8 种语言；Chrome 能给网页视频加字幕并翻译。

**"翻译质量高"要实事求是**：Earshot 用的 Parakeet、SenseVoice、苹果翻译，和 Transcrybe 等是同一批组件，没有做过对比测试。真正能拉开差距的是"用 Claude 润色"，但需要用户自己有订阅或 API key。

**Earshot 的差异**：区分说话人和按声音认人、摘要和章节、问单份或所有转写、口语教练和生词本、会议提醒、全部本机运行、可选 Claude / ChatGPT。对照：Otter 16.99 美元/月、Granola 14 美元/月、Notta 13.99 美元/月，都是云端、主打团队会议记录，很少把翻译和学语言做在一起。

**推向市场的障碍**：只支持 macOS 26 和 Apple 芯片；要分发最好有苹果开发者账号（每年 99 美元）做公证；上 Mac App Store 要适配沙盒，录系统声音、调用命令行工具可能受限；之后还有客服、机型兼容、每年跟进系统更新。

**建议的下一步**（未做）：
1. 先当个人工具和作品集。
2. 想试水就用最低成本：开源到 GitHub，在 V2EX、少数派、Reddit r/macapps 介绍，看几周反馈。
3. 有反响再选一个细分方向收费（如一次性 20–30 美元）：看日语、英语视频的中文用户；学语言的人（竞品最少）；注重隐私的专业人士。
4. 试水前要准备：英文介绍页、截图、开源前清理（检查密钥和个人信息）。

### 通话翻译的竞品和能不能赚钱（2026-10-07 补充）

起因：用 Google Voice 网页版给真人客服（TurboTax）打电话，说给会议听全程可用。录下的 BlackHole 声音很清楚，对方也基本听懂了（"I'm getting it all perfectly fine"）。但每句等约 3 秒，用户说中文时对方只听到静音，所以对方一再问 "can you hear me?"，还问 "Is this a robot?"。因此加了"播放开场说明"，并建议打电话时打开"同时送出我的原声"。

**通话翻译的竞品**：

| 类别 | 产品 | 做法 | 价格 |
|---|---|---|---|
| 打电话翻译应用 | [AI Call](https://blog.1aicall.com/best-real-time-phone-call-translation-apps-2026)、[Telelingo](https://www.telelingo.io/)、BabelPhone、[LiveLingo](https://www.livelingo.io/guides/real-time-voice-translation-guide)、EzDubs | 多数在应用里拨普通电话，云端翻译，对方不用装东西；自称延迟 0.5–2 秒（多为自家博客的说法） | 订阅，如 EzDubs 9.99 美元/月 |
| 系统自带 | 苹果 Phone 和 FaceTime 的实时翻译、Google Pixel、三星 Galaxy AI | 在默认电话里直接用，免费 | 免费 |
| 会议软件自带 | [腾讯会议 AI 同传](https://toolin.ai/blog/tencent-meeting-ai-interpreter)（中英，语音播报，3 秒以内）、Zoom、Teams、Meet | 只在自家会议里 | 商业版内含 |
| 会议同传平台 | Wordly、Kudo、Interprefy、[讯飞同传](https://tongchuan.iflyrec.com/) | 面向大会和企业 | 按场次或分钟 |

**苹果的实时翻译最接近，也是最大的威胁**：
- Phone 应用里，对方听到你的话的翻译语音，你也听到对方的翻译；FaceTime 只有字幕（[苹果说明](https://support.apple.com/en-al/123720)）。全在本机，要开 Apple 智能，只能一对一，只能用 Phone 应用（包括 Mac 上通过 iPhone 打的电话）。
- 语言：刚推出时只有英语、法语、德语、葡萄牙语、西班牙语，苹果说 2026 年内加入简体和繁体中文、日语、韩语、意大利语。用法：通话中点"更多"→ 实时翻译。
- 延迟：评测说从接近实时到"有时 5–10 秒"不等，也是一句说到后面甚至说完才翻（[Jaide Health](https://www.jaide-health.com/blog/putting-apples-live-translation-to-the-test)、[Macworld](https://www.macworld.com/article/3012435/airpods-live-translation-english-german-iphone-testing.html)）。对方同时听到原声和翻译，而且不知道是翻译电话时会很困惑；评测建议先用对方的语言提醒一句，评测时苹果还没有这个功能。
- 还没在本机实测：要用 Phone 应用打开实时翻译，打同一个客服电话，和 Earshot 比延迟、对方的反应。

**Earshot 的位置**：任何通话软件都能用（微信、Google Voice、Zoom、Phone、FaceTime），微信通话没看到别的方案；全在本机，不按分钟收费；双向（对方的话转写并翻成中文显示，你的话翻译后念给对方）；有开场说明；整通电话留下双语记录、摘要和录音。不足：延迟约 3 秒；要装 BlackHole 并重启，门槛高；只有 Mac；对方听到的语言只有中文、英文、日语。

**能不能赚钱（判断）**：能赚一些，但更像副业收入。
- 不利：巨头免费内置并在变好；BlackHole 是系统驱动，进不了 Mac App Store，安装门槛直接影响转化；各人设备和通话软件不同，客服成本高；目标人群很多人主要用手机打电话。
- 有利：痛点真实（海外、英语不够好的华人给客服、医生、学校、政府办事打电话）；巨头不管跨软件通话加本机隐私这个组合；没有服务器成本。
- 粗算：买断 30–50 美元卖 1000 份约 3–5 万美元，或订阅 5 美元/月留住 500 人约每年 3 万美元。再往上就要做 Windows、手机和云端，等于正面竞争。

**建议的下一步**（未做）：
1. 先做苹果实时翻译的对比实测（见上）。苹果在普通电话上已经差不多的话，卖点就是"苹果管不到的通话 + 记录"。
2. 用 2–4 周低成本验证：在小红书和海外华人社群发真实通话视频，放内测预约链接，看留邮箱和预付的人数。比如一个月有 100 人愿意付钱，再投入做一键安装 BlackHole、配置向导、开发者签名和收费。

## 商业化必须做的事（2026-10-07 整理，不是法律意见）

正式卖之前最好找律师过一遍。按"不做会出法律问题"的程度排：

**一、发布前必须做**
1. **开源组件的许可声明**（已做：帮助菜单和 DMG 里的第三方许可声明；SenseVoice 第 3 条仍待确认）：用到的库和模型都允许商用，但多数要求注明来源、附上许可证。FluidAudio、Kokoro 是 Apache 2.0（附全文）；Parakeet、Sortformer、WeSpeaker、pyannote community-1 是 CC BY 4.0（注明来源和修改，附链接）；pyannote 3.1 是 MIT；SenseVoice 是 FunASR 模型许可 v1.1（注明阿里和 FunAudioLLM，附条款）。⚠️ SenseVoice 许可第 3 条写着"仅供参考和学习"，是否限制商用有人提过疑问（[issue #334](https://github.com/QwenAudio/SenseVoice/issues/334)），要请律师确认或直接问阿里，不行就换中文模型。BlackHole 是 GPL-3.0，不打包进程序，让用户自己装。
2. **通话录音的同意**（已做：开场说明告知转写和录音、"保存通话录音"开关、设置里的提醒；用户协议还没写）：华盛顿州（RCW 9.73.030）、加州等十几个州要求通话各方都知道正在录音；违法在华盛顿属严重轻罪，最高 364 天监禁、罚款 5000 美元，对方还能索赔 1000 美元加律师费。要做：开场说明里告知录音，可以选择通话时不保存录音，用户协议写明遵守当地法律是用户的责任。
3. **从链接转写（yt-dlp）**：下载 YouTube 等平台的视频违反它们的服务条款，商业版去掉或只保留本地文件。
4. **用 Claude / ChatGPT 订阅**：通过用户登录的 Claude Code、Codex 提供功能，可能违反 Anthropic、OpenAI 的消费者条款，要核实；稳妥的做法是商业版只用 API key。
5. **名字和商标**：Earshot、Hibiki 都是常见词，上线前查美国商标局和 App Store 有没有同名，考虑注册商标。
6. **劳动合同**：有全职工作的话，先查合同里的知识产权和副业申报条款，决定产品归不归自己。

**二、开始收费前**
7. 隐私政策：说明录音和转写存在本机，打开 AI 功能时文字发给 Anthropic 或 OpenAI，以后加的崩溃报告收集什么。
8. 用户协议（EULA）和退款政策：免责声明，特别是医疗、法律等场合不能完全依赖机器翻译。
9. 注册公司（LLC），用公司申请苹果开发者账号（需要邓白氏编码）。
10. 收款和税：用 Paddle、Lemon Squeezy 这类代收代缴平台处理各国增值税和销售税。
11. 苹果开发者账号、Developer ID 签名和公证（脚本已准备好）。
12. 对照苹果对使用 Apple 智能模型的可接受使用要求（润色、摘要用到）。

**三、卖到中国才需要**
13. App Store 上架要 APP 备案；符合《个人信息保护法》，数据发给海外 AI 时涉及跨境传输规定。

## 录音中换语言和麦克风（2026-10-08，朋友试用的反馈）

朋友试用时问"为啥都不能点"：录音中语言、麦克风、电脑声音都是灰的。现在灰掉时会提示"先点停止"，"说给会议听"也已经能在录音中开关；剩下这三项还要停下才能改。

**想做成的样子**：录音中直接换，后台自动停掉相应的部分再接上，用户感觉不到中断，转写接着记在同一段里。

**难点**：
- 换语言要换识别模型（Parakeet 英语、日语，SenseVoice），还要重启苹果的灰字预览；新模型第一次加载要几秒，期间说的话要先缓存，加载好再补上，不然会丢字。
- 换麦克风或电脑声音要重建这一路的 `SourcePipeline`：区分说话人的 Sortformer 状态会清空，说话人编号可能变（像暂停再继续那样保留标签，要看能不能沿用）；录音文件要另起一段（新的 `Recording`）。
- 关掉某一路时，正在识别的最后一句要先收尾，不能截断。

**2026-10-08 已做"换麦克风"**（录音中在菜单里换，采集重启、识别不停）。**2026-10-20 已做"开关声音来源"**（见设计文档"录音中开关声音来源"）。剩下换语言。

**建议做法**：先做"换麦克风"（最常见：中途戴上或摘下耳机），复用暂停/继续的逻辑；换语言等自动识别语言足够好以后再看，多数人用"自动"就不需要中途换。

## 上手太复杂：对标 Transync AI 和首次设置向导（2026-10-08）

朋友试用后的评价："总体感觉不错，就是前期配置有点复杂。"他同事用 [Transync AI](https://www.tranfanyi.com.cn/)，但翻译没有 Earshot 准。

| | Transync AI | Earshot |
|---|---|---|
| 识别和翻译 | 云端，"边听边翻"的语音模型，宣传几乎零延迟 | 本机，整句说完再翻，约 3 秒 |
| 平台 | Mac、Windows、iPhone、安卓、网页 | Mac |
| 把译音送给对方 | AI 语音播报，男女声，可克隆声音 | Kokoro 自然语音，男女声 |
| 隐私 | 上传云端，宣称处理后立即删除 | 不上传 |
| 价格 | 海外 8.99 美元/月（10 小时），国内 399 元/月、4999 元/年 | 免费 |
| 上手 | 下载、进会议、自动开始 | 装 BlackHole、重启、允许运行、授权、下载翻译语言包…… |

它上手简单的原因：安装包自带虚拟声卡（朋友电脑上的 "Transync AI System Audio"），不用另装、不用重启；云端处理，不用下载模型，也不依赖苹果翻译语言包和 Apple 智能；有签名和公证。

**首次设置向导**（已做，见设计文档"首次设置向导"）：第一次打开时一步步走完，每步自动检测：
1. 常用语言和翻译语言（避免误选"中文"去听英文）。
2. 权限：麦克风、录制电脑声音。
3. 翻译语言包：在 Earshot 里直接调出苹果的下载窗口。
4. 模型：按所选语言提前下载，显示进度。
5. Apple 智能：检测能不能用，不能用时说明摘要的替代办法。

**以后再做**：
- （2026-10-08 改成"一键安装"：说给会议听菜单里下载官方安装包、校验后打开安装器，不用开终端。）把虚拟声卡打包进安装包，"说给会议听"不用另装 BlackHole。BlackHole 是 GPL-3.0，可以随安装包分发，但要附源码链接和许可说明；或者自己写一个驱动。
- Developer ID 签名和公证（脚本已准备好，等开发者账号）。
- 低延迟：边听边翻的语音模型（本机还没有合适的），或可选的云端识别（见上面"云端识别"一节）。

## 浮动录音条（像 Otter 那样，2026-10-09 用户提出）

（已做，2026-10-19：见设计文档"菜单栏和全局快捷键"里的"浮动录音条"）

打电话时要切回 Earshot 窗口才能暂停、停止，也看不出 Earshot 到底在不在录（用户截图里 Otter 在录，Earshot 停着）。Otter 有一个一直浮在最上面的小条：停止按钮、时长、继续。

**想做成的样子**：
- 开始录音时自动出现，停止后收起；设置里可以关掉。
- 显示录音状态和时长，按钮：暂停/继续、停止、打开 Earshot 窗口；暂停时显示"已暂停"，时长不走。
- 浮在所有窗口上面，可以拖动并记住位置；和浮动字幕一样用不会获得焦点的面板（`canBecomeKey == false`），点它不打断正在用的程序（比如通话窗口）。

**已有的**：暂停/继续（`togglePause`，工具栏和菜单栏）、连续 15 分钟没人说话自动停止（设置 → 音频）。没人说话时照常录音，只是没有文字。

## 投屏到电视时的字幕（AirPlay）

现状（2026-10-01 分析，**未实测**）：

| 投屏方式 | 字幕会不会上电视 |
|---|---|
| 投送视频本身（视频里的 AirPlay 按钮：Safari、Apple TV App、QuickTime） | **不会**。电视自己拉视频流播放，悬浮字幕是 Mac 上的窗口；声音也直接从电视出来，Mac 可能听不到，实时字幕都可能出不来 |
| 屏幕镜像 | 会。字幕窗口浮在最上层，全屏时也显示（`.fullScreenAuxiliary`） |
| 电视当扩展显示器 | 会，效果最好：视频和字幕都拖到电视那块屏幕上 |

待验证：声音改从电视出来后，进程 tap 还能不能录到（原理上和 AirPods 一样应该可以）；字幕在电视上的大小是否合适。

字幕文件：Apple TV 上的 Infuse 等播放器通过局域网播放 Mac 上的视频，会自动加载旁边的 `.srt`；QuickTime 投送不带外部字幕。

**可以做的功能**（已做，2026-10-21：用 AVFoundation 而不是 ffmpeg，见设计文档"导出"里的"带字幕的视频"；Earshot 在导出菜单，Hibiki 是一个勾选项）：生成"带字幕的视频"——用 ffmpeg 把中文字幕烧进画面，输出新视频，任何投屏方式、任何播放器都能看到字幕。代价：要重新编码（1 小时视频约几分钟到十几分钟），字幕不能再关掉。

## 云端识别（可选，2026-10-07 讨论，先测再决定）

**起因**：用户装了 Otter 桌面版做对比。看了它的程序：外壳是 Electron（窗口里就是 otter.ai 网页版），一个小的 Swift 程序用 Core Audio process tap 录电脑声音、同时录麦克风（和 Earshot 同一套接口），通过本机 WebSocket 交给网页，**转写在 Otter 云端**用它自研、未公开的模型完成；程序里没有本地模型，也没有第三方识别服务的名字。它不开通话降噪，所以和 Earshot 同时开不会把 Earshot 的麦克风压成静音。

**两种做法**

| 做法 | 好处 | 问题 |
|---|---|---|
| A. 接第三方云端识别（Deepgram、AssemblyAI、OpenAI、Soniox、Google 等），用户填自己的 API key，和 Claude API key 一样（推荐） | 开发量小；英语通常更准；实时流式；有的自带区分说话人 | 要联网、声音上传；按时长收费（每小时几毛到一美元，要查各家当前价格） |
| B. 自己搭 GPU 服务器跑 Whisper large-v3、Parakeet 等 | 模型自己选 | 要维护服务器、账号、安全；一个人做太重，不做 |

**放进 Earshot 的方式**：识别本来就是可替换的模块（`SpeechRecognizing`，已有 Parakeet、SenseVoice），加一个云端实现，在设置里选，**默认仍是本机**，只在用户主动打开时上传。苹果灰字预览、翻译、说给会议听、摘要都不用改；区分说话人用云端自带的或继续用本机 Sortformer。界面上写清楚会上传到第三方。

**顺序（已和用户确认）**

1. 用户先同时开 Otter 和 Earshot，用同一段英文声音（比如电脑上放的视频或播客）比准确度、出字速度、说话人区分；Otter 的转写导出后逐句对照。
2. 再用测试音频（中、英、日、韩、粤各一段），把 Earshot 本机和 1–2 家云端服务比准确度和速度（需要用户注册服务、提供 API key）。
3. 差距明显才加"云端识别"选项；差不多就保持纯本机。

**状态**：等第 1 步的结果。

### 云端对跨平台意味着什么

识别放到云端后，最难跨平台的"模型"这一层就不分平台了，但客户端还剩必须各平台自己写的部分：

| 功能 | 能交给云端吗 | 说明 |
|---|---|---|
| 识别、区分说话人 | 能 | Mac 和 Windows 结果一样 |
| 翻译、摘要、问答 | 能 | 现在是苹果本机翻译和 Apple 智能，可换成云端翻译和大模型 |
| 录电脑声音和麦克风 | 不能 | Mac 用 Core Audio，Windows 用 WASAPI loopback，各写一个小程序（Otter 也是网页外壳 + Swift 录音小程序） |
| 浮动字幕 | 不能 | 要浮在其他程序上，得用各平台的窗口接口 |
| 说给会议听 | 部分 | 语音合成可以上云；送进虚拟麦克风（Mac 的 BlackHole、Windows 的 VB-Cable 等）各平台自己做 |

全面上云的话，界面可以用网页或 Electron 一份代码两平台通用，每个平台只写几百行的录音、播放小程序。代价是不能离线、会议内容全部上传（丢掉现在最大的卖点）、按用量持续花钱；不让用户填自己的 key，就得自己做服务器、账号和计费。

**折中（倾向）**：Mac 版保留本机方案，加"云端识别"可选项；Windows 版如果本机模型不好做，可以直接用云端识别起步；两边约定同样的云端服务和数据格式，转写结果可以通用。

## README 补一段 Hibiki 的演示（2026-12-16）

仓库首页的演示 GIF 和带声音的视频只有 Earshot。Earshot 能用 `earshot://start`、`earshot://stop` 自己开始和停止，所以可以无人值守地录；Hibiki 没有链接控制，开始字幕必须点一下按钮，那次就没录。

做法：用仓库里合成的外语测试音频，配一个简单画面当"视频"，不用真实会议内容和有版权的片子，录下浮在上面的字幕。开始那一下由人点，或者用 computer-use 点。和 Earshot 的演示一样，出一个两倍速 GIF（放 `mac/docs/images/`）和一个原速带声音的 MP4（在 github.com 的 README 编辑器里上传），中英文两部分都放上。录之前备份设置、把声音输出切到 BlackHole、打开"共享屏幕时显示字幕"（否则录屏拍不到字幕），录完都改回来。

## 竞品：知了 Cicada（2026-12-16）

[wquguru/cicada](https://github.com/wquguru/cicada)，Apache 2.0。只读了 README、CHANGELOG、AGENTS.md 和仓库数据，没装来实测，下面关于识别准确度的比较是从架构推断的。

**概况**：2026-11-01 建库，六周 862 个提交，839 个出自一人（也用 AI 开发），4,681 星、777 fork，v1.11.0 两周约 1.8 万次下载。Mac（Apple 芯片和 Intel，已公证）、Windows、Linux、Android，iPhone / iPad 在 TestFlight；官网和四种语言的 README。

| | 知了 | Earshot |
|---|---|---|
| 识别 | 只用 Apple SpeechAnalyzer（Apple 芯片 Mac、iPhone 本机）；macOS 26 上 15–30 秒后本机重听校准；Intel Mac、Windows、Linux、Android 声音发云端（蚂蚁 Ming） | Apple 灰字预览，每句说完约 1 秒用 Parakeet / SenseVoice 重读定稿，按 Sortformer 的停顿和换人断句 |
| 翻译 | 默认 Google 翻译（联网），填 Ling key 用 Ling 大模型，Apple 本机翻译只是退回 | Apple Translation 本机 |
| 纪要 | 会中实时结构化纪要（总结、议题、结论、待办、鱼骨图、人名术语表，点结论跳回原话），必须填 Ling key | 会后用本机模型生成摘要和待办 |
| 说话人 | WeSpeaker 声纹，本机；记住的人下次自动认出 | 流式区分说话人，"我"固定，按声纹认人，回声剔除 |
| 同传 | 按住右 ⌥ 说话，或免按键并自动压低会议声音；BlackHole；可克隆自己的声音 | 说给会议听，本机神经语音，BlackHole |
| 其他 | 分享链接（自建 Cloudflare Worker，上传前拦截敏感内容）、纪要窗共享屏幕时看不到、自动存 Markdown 到 Obsidian 等文件夹、首次引导播放示例会议 | Hibiki 视频字幕和字幕文件、问所有转写、学语言功能 |
| 测试 | 单元测试只覆盖纯函数部分，真实声音靠人或 skill | 650 多个单元测试，加真模型和 BlackHole 端到端的集成测试 |
| 收费 | 客户端免费，AI 功能都引向 Ling（每月送 10 元额度），看起来是给 Ling 引流 | 未定 |

**Earshot 更强的地方**：文字也不出电脑（知了的文字默认发给 Google，纪要要云端模型），适合不能外发会议内容的人；在中国大陆不用代理（Google 翻译不通，知了 README 专门讲代理）；识别准确度没有明显优势（2026-12-17 实测，每种语言 24 句：清楚的语音苹果单独已经很准；Earshot 英语、普通话更好，韩语更差，见设计文档"准确度实测"）；麦克风和电脑声音分开、实时区分说话人；视频转字幕；测试和文档深度。

**Earshot 明显弱的地方**：只有 Mac、要 macOS 26 和 Apple 芯片、没公证、没官网和用户；没有会中实时纪要；上手门槛高（模型最多 1.8 GB）；同传没有按住说话、免按键压低会议声音和声音克隆；开发速度追不上一人加 AI 六周八百多个提交。

**结论**：不要正面拼"给中文用户的免费实时字幕和同传"，知了已经免费、开源、多平台且有势头。Earshot 的位置是"完全离线、准确"：不能外发会议内容的人、中国大陆用户、日韩粤语、视频字幕。求职时它是讲取舍的好例子：同类开源产品依赖云端，Earshot 选全本机和准确度优先，代价是什么，用哪些测试证明。

**值得借鉴的（只借思路，不抄代码），按值得做的顺序**：
1. （字幕窗已做，2026-12-16：`subtitlesVisibleWhenSharing`，默认看不到，设置 → 字幕 和 Hibiki 里可打开；会议提醒和浮动录音条也看不到。主窗口仍然看得到）字幕窗和笔记窗在共享屏幕、录屏、截图时看不到（窗口的 `sharingType = .none`），设置里可以打开"共享时让对方看到"。便宜，开会时很有用。
2. （已做，2026-12-17：README"联网清单"，`NetworkListTests` 核对地址）README 写一份"联网清单"：会连哪些地址、什么时候连。
3. 首次引导播放一段示例会议，马上看到效果。
4. 同传支持按住说话，或免按键并在说话时压低会议声音。
5. （已做，2026-12-17：笔记文件夹本来就自动同步、改名跟着改；现在开头带 YAML 属性，`NotesFolderSync.frontmatter`）每场会议自动存成带 frontmatter 的 Markdown，放进用户选的文件夹（如 Obsidian 库），改名后文件跟着更新。
6. 会中实时纪要，点结论或待办跳回原话；用本机模型做，保持全本机。

## 准确度（2026-12-17 实测之后）

见设计文档"准确度实测"。按值得做的顺序：
1. （已做，2026-12-17：设定韩语时用苹果的定稿，噪声 11.8% → 3.9%–6.8%，干净 1.4% 和苹果一样；噪声下还有几句因为苹果 3 秒内没定稿完退回 SenseVoice。自动识别的韩语没改，噪声下仍 11.3%）**韩语不如苹果单独**（24 句：干净 3.4% 对 1.4%、噪声 11.8% 对 3.1%、电话 4.5% 对 1.7%；粤语只有 3 句，噪声下 3.1% 对 0%）：韩语用 SenseVoice 定稿，它在噪声下重复音节。样本扩大后差距仍在，可以试韩语改用苹果的定稿结果（Earshot 本来就在跑苹果预览），再用基准测试比较。
2. **把样本做真**（2026-12-17 已扩大：英日中韩各 24 句，加了电话音质）：仍然是 `say` 的标准声音、一种语言一个声音；粤语没有声音可合成。还缺真人录音（自己录、取得同意）、会议室回声、多人抢话。
3. **Parakeet 日语会吞掉开头的短句**（2026-12-17 扩大样本时发现）：Kyoko 说"おはようございます。それでは週次の打ち合わせを始めましょう。"，两句之间只停 0.2 秒（不到断句的 0.3 秒），整段 5 秒交给 Parakeet，出来只有"それでは…"，第一个词的时间还是假的 0.00。同一段只给前 2.5 秒就认得出"おはようございます"；给 3.5 秒以上就丢，前面垫 0.5 秒静音也一样。设定日语时每次都这样，自动识别没有（先用 SenseVoice）。可能的改法：日语断句的停顿门槛降到 0.15 秒；或者窗口开头有声音、Parakeet 的第一个词却晚了一秒以上时，把开头单独再认一遍；或者 Apple 这段的文字开头比 Parakeet 多出整句时用 Apple 的补上。改之前先确认是不是只有这种"短句 + 短停顿"。（试过：设定日语时把断句的停顿从 0.3 秒降到 0.15 秒，结果完全不变，已撤回。）
4. （24 句的样本里没有再出现：自动识别和设定语言差不多，日语还更好）自动识别在噪声下更差（第一次 3 句样本里普通话 15.3% 对 11.9%）。
