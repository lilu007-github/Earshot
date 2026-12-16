# Earshot for Windows

**中文** | [English](README.en.md)

> 这是 Windows 版，代码都在仓库的 `windows/` 目录里。仓库总览（包括 Mac 版）见[上一级的 README](../README.md#中文)。

**状态：开发中（2026-10-29 开始），能跑但没发过版。** 第一个里程碑是 Mac 版简易版 Hibiki 的 Windows 对应物：监听电脑播放的声音，悬浮窗里出"原文 + 译文"双语字幕，给视频文件生成字幕文件，全部在本机完成。之后再做完整版 Earshot 的功能（区分说话人、历史、摘要、说给会议听）。

## 技术选型

| 层 | 选择 | 许可 | 为什么 |
|---|---|---|---|
| 核心语言 | Rust | — | 采集、识别、翻译都是原生库；一份代码在 Mac 上开发、测试，在 Windows 上跑 |
| 采集电脑声音 | flexaudio（Windows 用 WASAPI loopback，Mac 用 Core Audio process tap） | MIT | 不用装虚拟声卡；Mac 上也能跑，开发机就能测 |
| 识别 | 两段式：sherpa-onnx 流式 Zipformer（中英）出预览和句末，SenseVoiceSmall（中、英、日、韩、粤）把说完的句子重读一遍出定稿 | Apache-2.0；SenseVoice 是 FunASR Model Open Source License（须署名，和 Mac 版相同） | 流式、离线、CPU 就够；重读后五种语言都成句、带标点 |
| 翻译 | CTranslate2 跑 Opus-MT（中英互译，int8） | MIT / 模型 Apache-2.0（en→zh）、CC-BY-4.0（zh→en，须署名 Helsinki-NLP） | 本机离线翻译；不用 NLLB-200（非商业许可） |
| 界面 | Tauri 2（透明穿透的字幕窗、设置、托盘） | MIT / Apache-2.0 | 体积小，Rust 直接驱动 |
| 解码视频的声音 | symphonia（MP4/AAC、MKV、MP3、WAV、OGG）+ rubato 重采样 | MPL-2.0（按文件的弱 copyleft，原样使用没问题）/ MIT | 纯 Rust，不用 ffmpeg |

选型参考了开源项目 [AudioScript](https://github.com/niyongsheng/AudioScript)（MIT）的实践和它记下的 Windows 坑（见 CLAUDE.md），代码是自己写的。

## 结构

```
core/      earshot-core：与平台无关的逻辑，纯 Rust，有测试
engine/    earshot-engine：sherpa-onnx 流式识别、flexaudio 采集、CTranslate2 翻译
cli/       earshot-cli：命令行，转写 WAV 文件、实时听电脑声音，试参数用
scripts/   convert-mt-models.py 把 Opus-MT 转成 CTranslate2（开发者用）
app/       earshot-app：Tauri 界面，透明置顶的字幕窗加一个控制窗（无 Node 工具链，页面是纯 HTML / JS）
docs/      设计文档
```

`core/src` 里的文件：

```
lib.rs          crate 说明和采样率常量（16 kHz 单声道）
segment.rs      段落：先是会被改写的"预览"（partial），说完变成冻结的"定稿"（final），同一句 id 不变
endpoint.rs     一句话什么时候结束：字幕和听写两套参数，并换算成 sherpa-onnx 的三条规则（默认值是 0，必须显式设置）
chunker.rs      把采集到的任意长度音频切成 100 毫秒一块
asr.rs          识别器接口（喂音频，返回变化了的段落）
transcript.rs   转写：预览原地替换、定稿冻结、译文只接受对应当时原文的那份；导出 SRT（原文 / 译文 / 双语）和 Markdown
subtitle_files.rs 字幕文件的命名（视频名.zh.srt、视频名.en-zh.srt）和内容
text.rs         把模型全大写的英文改回正常大小写
translate.rs    翻译器接口和有界队列（翻译线程跟不上时丢最旧的）
```

`engine/src` 里的文件：

```
lib.rs          crate 说明
download.rs     第一次运行时下载模型：识别模型从 GitHub 流式经 bzip2、tar 解包只留需要的文件，翻译模型从发布仓库下载并核对 SHA-256，都先写临时目录成功后才改名
capture.rs      用 flexaudio 采集电脑声音或麦克风（Windows 是 WASAPI loopback，Mac 是 Core Audio process tap），工作线程轮询，每块交给调用方；权限被拒、源在出声却全是静音时通知
models.rs       模型存放目录（EARSHOT_MODEL_DIR 或用户缓存）；流式模型要哪几个文件（encoder、joiner 用 int8，decoder 用 fp32）
streaming.rs    sherpa-onnx 流式识别：每 100 毫秒一块喂进去，预览随之改写，端点规则判定句末就出定稿
offline.rs      第二遍：SenseVoice 把流式模型切出的每句音频重读一遍，替换定稿的文字（`TwoStageRecognizer`）
media.rs        用 symphonia 解出视频或音频文件的声音，混成单声道，rubato 重采样到 16 kHz
subtitles.rs    给文件做字幕：解码、两段式识别、翻译不是目标语言的句子、写两个 SRT
translation.rs  Opus-MT 中英互译（CTranslate2 int8）：Marian 的两套分词器、按文字判断方向、翻译线程
wav.rs          读 16 kHz 的 WAV 文件（测试和命令行用）
```

`app` 里的文件：

```
src/main.rs      Tauri 入口和命令：开始 / 停止、来源、翻译开关、字幕窗锁定与显示、导出 SRT、给选中的视频做字幕文件；托盘菜单（开始 / 停止、显示窗口、显示 / 隐藏字幕、退出），关控制窗只是隐藏
capabilities/default.json  两个窗口的权限：核心 API 和文件选择对话框
src/session.rs   一次会话：采集线程 → 100 毫秒块 → 识别线程 → 转写 → 两个窗口；定稿进翻译队列，翻译线程启动时建好
tauri.conf.json  两个窗口：main（控制）和 overlay（透明、无边框、置顶、不进任务栏）
ui/index.html, main.js      控制窗：开始 / 停止、来源、翻译、显示 / 锁定字幕、字幕样式（字号、是否显示原文、底色深浅、显示几句）、最近几句、复制 SRT；“选择视频文件”给每个视频做字幕文件并显示进度；第一次运行提示下载识别模型并显示进度
ui/overlay.html, overlay.js 字幕窗：最新几句，预览暗一点，译文更大，样式由控制窗通过 style 事件下发；按住拖动
ui/style.css                两个窗口的样式
icons/           图标（source.png 是占位图，`cargo tauri icon` 生成其余）
```

`engine/tests/streaming.rs` 用 Mac 版的测试音频（`../mac/Tests/EarshotTests/Fixtures`）真的识别英语和中文对话，`engine/tests/two_stage.rs` 用两段式识别英、中、日、韩、粤五段，`engine/tests/translation.rs` 真的翻译两句话，`engine/tests/subtitles.rs` 给 Mac 版的 MP4 测试视频做出中文和双语字幕文件，没有模型时跳过。`cli/src/main.rs` 是命令行。

## 构建与测试

```sh
cd windows
cargo run -p earshot-cli -- fetch-models     # 一次：下载两个识别模型和两个翻译模型（压缩包共约 1.7 GB，留下约 460 MB）到 ~/Library/Caches/earshot-windows/models
cargo test
cargo fmt --all && cargo clippy --all-targets -- -D warnings
cargo run -p earshot-cli -- transcribe ../mac/Tests/EarshotTests/Fixtures/conversation.wav [--srt] [--pause-ms 500] [--max-ms 8000]
cargo run -p earshot-cli -- listen [--mic] [--seconds 30]   # 实时识别电脑声音（或麦克风），预览在行内改写，定稿留下
cargo run -p earshot-cli -- transcribe FILE.wav --translate   # 两个命令都可加 --translate：每句定稿下面出中英互译
cargo run -p earshot-cli -- fetch-models                      # 下载两个识别模型（界面里第一次运行也会提示下载）
cargo run -p earshot-cli -- transcribe FILE.wav --streaming-only   # 只用流式模型，不做第二遍，用来对比
cargo run -p earshot-cli -- subtitles VIDEO.mp4 [--into zh|en]  # 在视频旁边生成 视频名.zh.srt 和 视频名.en-zh.srt
cargo run -p earshot-app                                      # 界面：控制窗 + 字幕窗（Mac 上也能跑，用来开发）
cargo tauri build                                            # 在 app/ 里：打包安装程序（Windows 上出 .msi / .exe）
```

第一次构建会下载 sherpa-onnx 的预编译静态库（需要能连 GitHub），并从源码编译 CTranslate2（需要 CMake 和 C++ 编译器，`brew install cmake`）。Mac 上识别 25 秒的对话约 1.3 秒。

翻译模型是我们转换的，放在发布仓库的 `models-mt-1` 发布里（`lilu007-github/Earshot-releases`，发布说明写明许可和 SHA-256），`fetch-models` 和界面会和识别模型一起下载并校验。要重新转换时，用装了 ctranslate2、transformers、sentencepiece、torch、protobuf 的 Python 运行 `python3 scripts/convert-mt-models.py`，得到 `opus-mt-en-zh-ct2`、`opus-mt-zh-en-ct2`（各 82 MB），打成 .tar.gz 上传到新的发布并把 `models.rs` 里的 SHA-256 换掉。

Mac 上开发、测试核心；推送后 GitHub Actions（仓库根目录 `.github/workflows/windows.yml`）在 Windows 上编译并跑测试，测试通过后再打一个安装包（MSI 和 NSIS 的 .exe）作为 run 的 artifact `earshot-windows-installer`，在 run 页面下载就能在 Windows 电脑上试。`gh run list --workflow windows.yml` 看结果，`gh run download <id> -n earshot-windows-installer` 下载安装包。

## 文档

- [CHANGELOG.md](CHANGELOG.md)：每个版本改了什么。
- [docs/DESIGN.md](docs/DESIGN.md)：设计和取舍。
- Mac 版的设计文档 `../mac/docs/DESIGN.md` 是产品参考。
