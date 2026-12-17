

# Earshot

**English** | [中文](#中文)

**Earshot is an on-device meeting transcriber and translator for macOS and Windows: it listens to the microphone and to the computer's own audio, labels who is speaking, and translates live, without sending audio or text off the machine.**

It handles English, Japanese, Mandarin, Korean and Cantonese, including several languages in one conversation. The Mac app is in use and handed out to testers; the Windows version is in development.

![Earshot transcribing a Japanese, Mandarin and English conversation live, with an English translation under each sentence](mac/docs/images/earshot-demo.gif)

*A synthesized conversation in Japanese, then Mandarin, then English, played through the Mac (shown at 2× speed). Each sentence is recognized in its own language, given a speaker, and translated into English, all on the device.*

The same run at normal speed, with sound:

https://github.com/user-attachments/assets/628f1966-4931-4314-bcc5-fb64db36607b

## What it does

- **Live transcript of both sides of a call.** The microphone and system audio (Zoom, Teams, FaceTime, a browser tab) are captured separately, so "me" and "them" never mix. A grey preview appears as people speak, and each sentence is finalized about a second after it ends.
- **Who said what.** Speakers are separated by voice and numbered; the user's enrolled voice is always "Me", and people named once are recognized in later recordings from a stored voiceprint, not audio.
- **Live translation** into Chinese, English or Japanese under every paragraph, plus floating subtitles that never take focus from the video or call underneath.
- **Speak to Meeting.** What the user says is translated and spoken into a virtual microphone with an on-device neural voice, so the other side of a call hears it in their language.
- **After the meeting.** Playback from any paragraph, editing with undo, summaries and action items from the on-device language model, questions across all transcripts, and export to Markdown, Word, PDF and subtitle files.
- **Hibiki**, a second app built from the same code: foreign-language video in, subtitles out, live or as subtitle files.

## Architecture

```
 microphone ─┐                      ┌─ Apple SpeechAnalyzer ── grey live preview
             ├─ one pipeline each ──┤
 system audio┘  (Core Audio tap)    ├─ Sortformer diarization ─┐
                                    └─ 16 kHz audio buffer ─────┤
                                                                ▼
                                    commit loop: cut at a pause or a change of speaker,
                                    re-recognize the sentence with Parakeet (en, ja) or
                                    SenseVoice (zh, ko, yue, language detection)
                                                                ▼
                                    transcript ── Apple Translation ── subtitles, export, summary
```

Each audio source has its own pipeline: a fast preview from Apple's speech recognizer, streaming speaker diarization, and a commit loop that finalizes one sentence at a time with a more accurate model. Sentences are cut where diarization sees a pause or a new speaker, not where Apple's recognizer says a result is final, because in Japanese those "final" results can run past ten seconds and span several speakers.

## Key decisions

- **Everything on the device.** Meetings are private by nature, and many users can't send them to a cloud service. Running locally also means no per-minute cost, no account, and it works offline. The price is model downloads (up to 1.8 GB with every language), a recent Mac (macOS 26, Apple Silicon), and doing work the cloud would do for free, such as keeping several Core ML models loaded and fed in real time. Optional AI features (polishing translations, summaries with Claude or ChatGPT) are off by default, and the app shows when one sends text off the Mac. Everything that goes online, and when, is listed in [Network use](mac/README.en.md#network-use).
- **Two passes instead of one model.** Users want words on screen immediately, and the most accurate models are not streaming. A cheap streaming recognizer gives the preview, and a stronger one re-reads each finished sentence. Measured against Apple's recognizer alone (below), the second pass pays off for English and Mandarin, with fewer errors and properly punctuated sentences; for Korean it didn't, so Korean now takes Apple's own final text.
- **Each platform uses its own strengths, with no shared code.** On the Mac: Core Audio process taps (no virtual sound card to install), Apple's SpeechAnalyzer and Translation frameworks, and Core ML models on the Neural Engine through FluidAudio. On Windows none of that exists, so the Windows version is a Rust core with WASAPI loopback capture, sherpa-onnx for recognition and Opus-MT on CTranslate2 for translation, with a Tauri interface. A shared core would have meant the lowest common denominator on both. The Rust core is developed and tested on the Mac, and GitHub Actions builds and tests it on Windows and packages the installer.
- **Licences checked before a model is adopted.** Every model and library is chosen for a licence that allows commercial use (NLLB-200 was rejected for its non-commercial licence). A model catalog in the code lists each one with its source and licence, and a test fails if the third-party notices or READMEs miss one.

## Engineering practice

- **Tests with every change.** The Mac app has about 16,000 lines of Swift and 10,000 lines of tests: more than 650 unit tests, plus integration tests that run the real models over synthesized multilingual conversations and play audio through a virtual device (BlackHole) to test capture end to end. Every bug fix comes with the test that would have caught it.
- **Claims measured, including the unflattering results.** A benchmark synthesizes 24 meeting sentences per language and runs them, clean, with noise and at phone quality, through Apple's recognizer alone and through Earshot, scoring the error rates. A first, smaller run suggested the second pass cut errors by a third; the larger one showed that rested on a sentence or two. For clear speech Apple alone is about as accurate on average: Earshot is better for English and Mandarin, was clearly worse for Korean (11.8% against 3.1% in noise), and with Japanese set it drops a short opening sentence. The numbers drove two changes: Korean now takes Apple's own final text (noise 11.8% → 3.9–6.8%, clean level with Apple), and a sentence heard as the wrong language is read again in the chosen one. The Japanese one is next ([details](mac/docs/DESIGN.en.md#accuracy-measured-how-much-two-passes-add-over-apple-alone-2026-12-17)).
- **Real-world failures turned into fixes and written down.** Examples from the [lessons log](mac/docs/LESSONS.en.md) (58 entries): a Zoom call switched the output device to 32 kHz while the Core Audio tap kept reporting 48 kHz, so the other side was recorded fast and chopped (diagnosed from the recording, repaired, then fixed by following the device's rate); two simultaneous loads of one Core ML model corrupted memory (every model now loads once through a single gate); dropped capture buffers shifted every later timestamp (capture now carries host times and fills gaps with silence).
- **Design decisions in writing.** [DESIGN](mac/docs/DESIGN.en.md) explains how each part works and why, with measurements; [BACKLOG](mac/docs/BACKLOG.en.md) and the changelogs track what is done and deferred. All docs are kept in English and Chinese.
- **Built with an AI pair programmer.** Development uses Claude Code; the architecture, trade-offs and test strategy are the author's, and the instructions it works under are in the repository (`CLAUDE.md`).

## Build and run

Mac (macOS 26 or later on Apple Silicon, Swift 6 toolchain; Xcode or the Command Line Tools):

```sh
cd mac
./scripts/setup-signing.sh   # once: a local signing identity, so macOS remembers permissions
./scripts/build.sh           # builds build/Earshot.app and build/Hibiki.app
open build/Earshot.app
./scripts/test.sh            # unit tests; add --integration for the real-model tests
```

Windows (Rust; develops on macOS too):

```sh
cd windows
cargo run -p earshot-cli -- fetch-models   # once: recognition and translation models
cargo test
cargo run -p earshot-app                   # the interface
```

Details: [mac/README.en.md](mac/README.en.md), [windows/README.en.md](windows/README.en.md).

## Status

| | Status |
|---|---|
| macOS | Version 0.16, in daily use and handed out to testers as DMGs with an update check. Locally signed, not yet notarized. |
| Windows | In development since 2026-10-29. Live subtitles with Chinese–English translation and subtitle files for videos work; CI builds the installer. Not yet released. |

## Repository layout

```
mac/        The Mac app: Swift / SwiftUI code, tests, scripts, docs
windows/    The Windows app: Rust workspace (core, engine, cli, Tauri app), docs
```

The two versions share no code and are developed in their own folders. This README holds both languages; every other Chinese document has an English twin next to it (`.en.md`) with the same headings.

## License

Apache License 2.0. See [LICENSE](LICENSE). The models and libraries Earshot downloads or links keep their own licences, listed in the third-party notices below.

## Acknowledgments

Earshot builds on [FluidAudio](https://github.com/FluidInference/FluidAudio) (Parakeet, Sortformer, SenseVoice and Kokoro on Core ML), [SenseVoice](https://github.com/FunAudioLLM/SenseVoice), [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), [WeSpeaker](https://github.com/wenet-e2e/wespeaker) and [BlackHole](https://github.com/ExistentialAudio/BlackHole). Full notices: [mac/Resources/ThirdPartyNotices.txt](mac/Resources/ThirdPartyNotices.txt).

---

# 中文

[English](#earshot) | **中文**

**Earshot 是一个在本机运行的会议转写和翻译工具，有 macOS 和 Windows 两个版本：它同时听麦克风和电脑自己的声音，分清是谁在说话，实时翻译，音频和文字都不离开这台电脑。**

支持英语、日语、普通话、韩语和粤语，一段对话里混着几种语言也行。Mac 版已在日常使用并发给测试用户；Windows 版在开发中。

![Earshot 实时转写一段日语、普通话和英语混说的对话，每句下面是英文翻译](mac/docs/images/earshot-demo.gif)

*一段合成的对话，先日语、再普通话、最后英语，从 Mac 上播放（两倍速）。每句按它自己的语言识别、标上说话人、翻译成英文，全部在本机完成。*

同一段的原速版本，带声音：

https://github.com/user-attachments/assets/628f1966-4931-4314-bcc5-fb64db36607b

## 能做什么

- **通话双方的实时转写。** 麦克风和电脑声音（Zoom、Teams、FaceTime、浏览器标签页）分开采集，"我"和"对方"不会混在一起。说话时先出灰色预览，每句话结束约一秒后定稿。
- **谁说了什么。** 按声音区分说话人并编号；用户录过自己的声音后，始终标为"我"；命名过一次的人，以后的录音里凭保存的声纹认出来，不保存音频。
- **实时翻译**成中文、英文或日文，显示在每段下面；还有浮动字幕，永远不抢视频或通话窗口的焦点。
- **说给会议听。** 把用户说的话翻译后，用本机的神经网络语音说进虚拟麦克风，通话另一方听到的是他们的语言。
- **会后。** 从任意一段回放，带撤销的编辑，本机大模型写的摘要和待办，跨所有转写提问，导出 Markdown、Word、PDF 和字幕文件。
- **Hibiki（同声字幕）**，同一份代码打包的第二个 App：外语视频进去，字幕出来，可以边看边出，也可以生成字幕文件。

## 架构

```
 麦克风 ────┐                      ┌─ 苹果 SpeechAnalyzer ── 灰色实时预览
            ├─ 每路一条流程 ────────┤
 电脑声音 ──┘  （Core Audio tap）   ├─ Sortformer 区分说话人 ─┐
                                    └─ 16 kHz 音频缓存 ────────┤
                                                               ▼
                                    定稿循环：在停顿或换人处切句，
                                    用 Parakeet（英、日）或 SenseVoice
                                    （中、韩、粤，兼识别语言）重新识别这一句
                                                               ▼
                                    转写 ── 苹果翻译 ── 字幕、导出、摘要
```

每路声音一条流程：苹果的语音识别给出快速预览，流式区分说话人，定稿循环用更准的模型一句一句定稿。切句看的是说话人区分给出的停顿和换人，而不是苹果识别器说"这句结束了"：日语里那种"结束"可以拖过十秒、跨好几个人。

## 关键取舍

- **全部在本机。** 会议内容本来就私密，很多人不能把它交给云服务。本机运行还意味着不按分钟收费、不用账号、断网也能用。代价是要下载模型（所有语言合计最多 1.8 GB）、要较新的 Mac（macOS 26、Apple 芯片），以及云端替你做掉的事要自己做，比如实时让好几个 Core ML 模型同时加载和运转。可选的 AI 功能（用 Claude 或 ChatGPT 润色翻译、写摘要）默认关闭，开了以后界面会标明文字发出了 Mac。什么时候联网、连到哪里，全部列在[联网清单](mac/README.md#联网清单)。
- **两遍识别，而不是一个模型。** 用户要马上看到字，而最准的模型不是流式的。便宜的流式识别器给预览，更强的模型重读每一句说完的话。和苹果单独识别实测比较（见下），第二遍在英语和普通话上值得：错得更少、分句和标点完整；韩语上不值得，所以韩语改用苹果自己的定稿。
- **各平台用自己的长处，不共用代码。** Mac 上：Core Audio 进程 tap（不用装虚拟声卡）、苹果的 SpeechAnalyzer 和翻译框架、通过 FluidAudio 跑在神经网络引擎上的 Core ML 模型。Windows 上这些都没有，所以 Windows 版是 Rust 核心：WASAPI 回环采集、sherpa-onnx 识别、CTranslate2 上的 Opus-MT 翻译，界面用 Tauri。共用一个核心，两边都只能取最低公分母。Rust 核心在 Mac 上开发和测试，GitHub Actions 在 Windows 上编译、测试并打包安装程序。
- **先查许可再用模型。** 每个模型和库都选允许商用的许可（NLLB-200 因为是非商用许可而没用）。代码里的模型清单写明每个模型的来源和许可，第三方声明或 README 漏写哪个，测试就失败。

## 工程做法

- **每次改动都带测试。** Mac 版约 16,000 行 Swift 代码、10,000 行测试：650 多个单元测试，加上集成测试：用真模型跑合成的多语言对话，并通过虚拟声卡（BlackHole）放音来端到端测试采集。每个修复都带上本来能发现它的测试。
- **用数字说话，不好看的结果也写出来。** 一个对比测试为每种语言合成 24 句会议用语，干净、加噪声、电话音质各一遍，分别交给苹果单独识别和 Earshot，算错误率。第一次样本小，看起来第二遍能少三分之一的错；样本扩大后发现那只是一两句的差别。清楚的语音苹果单独平均差不多一样准：Earshot 英语和普通话更好，韩语原来明显更差（噪声下 11.8% 对 3.1%），设定日语时会丢开头的短句。这些数字带出了两个改动：韩语改用苹果自己的定稿（噪声 11.8% → 3.9–6.8%，干净时和苹果一样），听成别的语言的句子用所选语言再认一遍。日语那个是下一个（[详情](mac/docs/DESIGN.md#准确度实测两遍比苹果单独好多少2026-12-17)）。
- **真实使用中的故障变成修复，并写下来。** [开发记录](mac/docs/LESSONS.md)（58 条）里的例子：一次 Zoom 通话把输出设备切到 32 kHz，Core Audio tap 却仍报告 48 kHz，对方的声音录成了快进加断续（从录音文件诊断、修复录音，再改成跟随设备的采样率）；同一个 Core ML 模型同时加载两次会破坏内存（现在每个模型都经同一个入口只加载一次）；采集丢的缓冲让后面所有时间都错位（现在采集带上硬件时间，缺口补静音）。
- **设计决定都写成文档。** [DESIGN](mac/docs/DESIGN.md) 说明每部分怎么工作、为什么这样做，附实测数据；[BACKLOG](mac/docs/BACKLOG.md) 和更新日志记录做完和推迟的事。所有文档都有中英两份。
- **和 AI 结对开发。** 开发中使用 Claude Code；架构、取舍和测试策略由作者决定，它遵守的开发规则就在仓库里（`CLAUDE.md`）。

## 构建和运行

Mac（macOS 26 及以上、Apple 芯片，Swift 6 工具链；Xcode 或命令行工具都行）：

```sh
cd mac
./scripts/setup-signing.sh   # 只需一次：本机签名证书，让 macOS 记住权限
./scripts/build.sh           # 生成 build/Earshot.app 和 build/Hibiki.app
open build/Earshot.app
./scripts/test.sh            # 单元测试；加 --integration 跑真模型的测试
```

Windows（Rust；在 macOS 上也能开发）：

```sh
cd windows
cargo run -p earshot-cli -- fetch-models   # 只需一次：识别和翻译模型
cargo test
cargo run -p earshot-app                   # 界面
```

详见 [mac/README.md](mac/README.md)、[windows/README.md](windows/README.md)。

## 现状

| | 状态 |
|---|---|
| macOS | 0.16 版，日常在用，以 DMG 发给测试用户，带更新检查。本机签名，尚未公证。 |
| Windows | 2026-10-29 开始开发。带中英翻译的实时字幕、给视频生成字幕文件已能用；CI 打包安装程序。尚未发布。 |

## 仓库结构

```
mac/        Mac 版：Swift / SwiftUI 代码、测试、脚本、文档
windows/    Windows 版：Rust 工作区（core、engine、cli、Tauri 界面）、文档
```

两个版本不共用代码，各在自己的目录里开发。这份 README 中英都在一个文件里；其余每份中文文档旁边都有同名的英文版（`.en.md`），标题一致。

## 授权协议

Apache License 2.0，见 [LICENSE](LICENSE)。Earshot 下载或链接的模型和库保留各自的许可，列在下面的第三方声明里。

## 致谢

Earshot 建立在 [FluidAudio](https://github.com/FluidInference/FluidAudio)（Core ML 上的 Parakeet、Sortformer、SenseVoice 和 Kokoro）、[SenseVoice](https://github.com/FunAudioLLM/SenseVoice)、[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)、[WeSpeaker](https://github.com/wenet-e2e/wespeaker) 和 [BlackHole](https://github.com/ExistentialAudio/BlackHole) 之上。完整声明见 [mac/Resources/ThirdPartyNotices.txt](mac/Resources/ThirdPartyNotices.txt)。
