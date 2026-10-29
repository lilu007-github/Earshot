# Earshot for Windows

**中文** | [English](README.en.md)

> 这是 Windows 版，代码都在仓库的 `windows/` 目录里。仓库总览（包括 Mac 版）见[上一级的 README](../README.md)。

**状态：开发中（2026-10-29 开始），还不能用。** 第一个里程碑是 Mac 版简易版 Hibiki 的 Windows 对应物：监听电脑播放的声音，悬浮窗里出"原文 + 译文"双语字幕，给视频文件生成字幕文件，全部在本机完成。之后再做完整版 Earshot 的功能（区分说话人、历史、摘要、说给会议听）。

## 技术选型

| 层 | 选择 | 许可 | 为什么 |
|---|---|---|---|
| 核心语言 | Rust | — | 采集、识别、翻译都是原生库；一份代码在 Mac 上开发、测试，在 Windows 上跑 |
| 采集电脑声音 | flexaudio（Windows 用 WASAPI loopback，Mac 用 Core Audio process tap） | MIT | 不用装虚拟声卡；Mac 上也能跑，开发机就能测 |
| 识别 | sherpa-onnx 流式 Zipformer（中英双语模型，内置）；以后可加 Qwen3-ASR 等 | Apache-2.0 | 流式、离线、CPU 就够 |
| 翻译 | CTranslate2 跑 Opus-MT（中英互译） | MIT / 模型 Apache-2.0（en→zh）、CC-BY-4.0（zh→en，须署名） | 本机离线翻译；不用 NLLB-200（非商业许可） |
| 界面 | Tauri 2（透明穿透的字幕窗、设置、托盘） | MIT / Apache-2.0 | 体积小，Rust 直接驱动 |

选型参考了开源项目 [AudioScript](https://github.com/niyongsheng/AudioScript)（MIT）的实践和它记下的 Windows 坑（见 CLAUDE.md），代码是自己写的。

## 结构

```
core/      earshot-core：与平台无关的逻辑，纯 Rust，有测试
engine/    （计划）sherpa-onnx 识别、CTranslate2 翻译、flexaudio 采集
cli/       （计划）命令行，用 Mac 版的测试音频做集成测试
app/       （计划）Tauri 界面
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
translate.rs    翻译器接口和有界队列（翻译线程跟不上时丢最旧的）
```

## 构建与测试

```sh
cd windows
cargo test
cargo fmt --all && cargo clippy --all-targets -- -D warnings
```

Mac 上开发、测试核心；推送后 GitHub Actions（仓库根目录 `.github/workflows/windows.yml`）在 Windows 上编译并跑测试，`gh run list --workflow windows.yml` 看结果。

## 文档

- [CHANGELOG.md](CHANGELOG.md)：每个版本改了什么。
- [docs/DESIGN.md](docs/DESIGN.md)：设计和取舍。
- Mac 版的设计文档 `../mac/docs/DESIGN.md` 是产品参考。
