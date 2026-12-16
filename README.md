# Earshot

**中文** | [English](README.en.md)

**Earshot 是一个在本机运行的会议转写和翻译工具，有 macOS 和 Windows 两个版本：它同时听麦克风和电脑自己的声音，分清是谁在说话，实时翻译，音频和文字都不离开这台电脑。**

支持英语、日语、普通话、韩语和粤语，一段对话里混着几种语言也行。Mac 版已在日常使用并发给测试用户；Windows 版在开发中。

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

- **全部在本机。** 会议内容本来就私密，很多人不能把它交给云服务。本机运行还意味着不按分钟收费、不用账号、断网也能用。代价是要下载模型（所有语言合计最多 1.8 GB）、要较新的 Mac（macOS 26、Apple 芯片），以及云端替你做掉的事要自己做，比如实时让好几个 Core ML 模型同时加载和运转。可选的 AI 功能（用 Claude 或 ChatGPT 润色翻译、写摘要）默认关闭，开了以后界面会标明文字发出了 Mac。
- **两遍识别，而不是一个模型。** 用户要马上看到字，而最准的模型不是流式的。便宜的流式识别器给预览，更强的模型重读每一句说完的话，转写既及时又准确。
- **各平台用自己的长处，不共用代码。** Mac 上：Core Audio 进程 tap（不用装虚拟声卡）、苹果的 SpeechAnalyzer 和翻译框架、通过 FluidAudio 跑在神经网络引擎上的 Core ML 模型。Windows 上这些都没有，所以 Windows 版是 Rust 核心：WASAPI 回环采集、sherpa-onnx 识别、CTranslate2 上的 Opus-MT 翻译，界面用 Tauri。共用一个核心，两边都只能取最低公分母。Rust 核心在 Mac 上开发和测试，GitHub Actions 在 Windows 上编译、测试并打包安装程序。
- **先查许可再用模型。** 每个模型和库都选允许商用的许可（NLLB-200 因为是非商用许可而没用）。代码里的模型清单写明每个模型的来源和许可，第三方声明或 README 漏写哪个，测试就失败。

## 工程做法

- **每次改动都带测试。** Mac 版约 16,000 行 Swift 代码、10,000 行测试：650 多个单元测试，加上集成测试：用真模型跑合成的多语言对话，并通过虚拟声卡（BlackHole）放音来端到端测试采集。每个修复都带上本来能发现它的测试。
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

两个版本不共用代码，各在自己的目录里开发。每份中文文档旁边都有同名的英文版（`.en.md`），标题一致。

## 致谢

Earshot 建立在 [FluidAudio](https://github.com/FluidInference/FluidAudio)（Core ML 上的 Parakeet、Sortformer、SenseVoice 和 Kokoro）、[SenseVoice](https://github.com/FunAudioLLM/SenseVoice)、[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)、[WeSpeaker](https://github.com/wenet-e2e/wespeaker) 和 [BlackHole](https://github.com/ExistentialAudio/BlackHole) 之上。完整声明见 [mac/Resources/ThirdPartyNotices.txt](mac/Resources/ThirdPartyNotices.txt)。
