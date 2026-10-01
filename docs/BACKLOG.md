# Backlog

**中文** | [English](BACKLOG.en.md)

还没做、但想做的事。做之前先在这里更新状态和结论。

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

## 热词增强（让模型直接认对自定义词汇）

现在的"自定义词汇"是定稿后的文字替换：只能改正已知的错法（"lou lee" → "Lu Li"），改不了没见过的错法。FluidAudio 有 `VocabularyBoostingSession`：用一个单独的 CTC 模型（parakeet-ctc-110m，约 100 MB）在音频里找词表里的词，再重新打分改写 Parakeet 的结果。

没做的原因：
- 改写后只有文字，没有逐词时间；而 Earshot 要靠逐词时间把一个窗口分给两个说话人。需要只在单人窗口里用，或者自己把新文字对齐回旧的时间。
- 只支持英语（CTC 模型是英语的），日语、中文用不上。
- 要多下载一个模型，还要准备带人名的测试音频来证明确实变准了。

苹果 SpeechAnalyzer 的 `contextualStrings` 只影响灰字预览，定稿用的是 Parakeet，价值不大。
