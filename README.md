# Earshot

**中文** | [English](README.en.md)

本机实时转写和翻译：把对话转成文字、分清是谁在说话、翻译成你需要的语言，还能把你说的话翻译后说进会议。音频和文字都不上传。

## 平台

| 平台 | 目录 | 说明 |
|---|---|---|
| macOS | [`mac/`](mac/) | Swift / SwiftUI，用苹果的语音识别、翻译和本机模型。功能、构建和测试见 [mac/README.md](mac/README.md) |
| Windows | [`windows/`](windows/) | Rust 核心（sherpa-onnx、CTranslate2、flexaudio）加 Tauri 界面，2026-10-29 开始，开发中。见 [windows/README.md](windows/README.md) |

两个版本代码不共用（各自用自己平台的系统能力），分别在自己的目录里开发，互不影响。

## 仓库结构

```
mac/        Mac 版：代码、测试、脚本、文档
windows/    Windows 版：Rust 工作区、文档
shared/     计划中：两边共用、但不是代码的东西（模型清单、测试音频和期望结果、提示词、功能说明）
```

## 一起开发

- 只改自己平台的目录；改到 `shared/` 的时候走 PR，两边都看一下。
- 各自在分支上开发，通过 PR 合进 `main`。
- 文档中英双语，中文文件旁边有同名 `.en.md` 英文版，标题一致。
