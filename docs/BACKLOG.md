# Backlog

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

## 用 Claude 润色翻译

本机大模型试过，不可行（见开发记录第 20 条）：9 句里 2 句改坏（原样输出日语原文、输出英文），需要改的地方一处也没改对。

可以改用 Claude：效果会明显好（结合上下文、统一人名和专有名词、处理口语），但需要用户的 API key，翻译的文字会发到云端，会产生费用。做成可选功能，默认关闭。

## 认出所有常见的人

简化版"认出我"已经做了（登记自己的声音，麦克风里自动标成"我"）。完整版是认出所有常见的人（每周开会的同事等），改过的名字跨录音沿用：

- Sortformer 的登记只在一次录音里有效，最多 4 个槽位；跨录音认人需要单独的声纹模型（如 WeSpeaker）提取每段话的声纹，和已登记的人比对，再设阈值。
- 认错人比不认更糟，阈值要保守，并允许用户纠正。
- 声纹是生物特征数据：只存本机，可删除，要明确告诉用户。
- 适合反复和同一批人对话的场景；只看视频时价值不大。
