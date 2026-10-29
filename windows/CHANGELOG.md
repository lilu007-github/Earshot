# 更新日志

**中文** | [English](CHANGELOG.en.md)

## 未发布

- **字幕样式**（2026-10-29）：控制窗里可调字号、是否在译文上方显示原文、底色深浅、显示几句；设置记在本机，字幕窗打开时自己来要。
- **第一次运行下载识别模型**（2026-10-29）：控制窗提示下载（约 60 MB 有用文件，从 500 MB 的压缩包里流式只取四个文件），显示进度，下载完“开始”才可用；命令行 `fetch-models` 同样。翻译模型还没有下载来源，缺了只是不翻译。
- **界面**（2026-10-29）：Tauri 2 做的两个窗口。字幕窗透明、置顶、无边框，显示最新两句（预览暗一点）和译文，按住可拖动，可锁定让点击穿过；控制窗选来源（电脑声音 / 麦克风）、开关翻译、开始 / 停止、显示 / 锁定字幕、看最近几句、复制 SRT。模型在启动时后台加载。Mac 上能启动运行；Windows 上还没在真机试过。
- **中英互译**（2026-10-29）：`earshot-engine` 用 CTranslate2 跑 Opus-MT（int8，每个方向 82 MB），按句子的文字判断方向；翻译在单独线程上按队列进行。`earshot-cli` 两个命令都可加 `--translate`。模型由 `scripts/convert-mt-models.py` 转换，还没放到发布仓库供下载。
- **采集电脑声音**（2026-10-29）：`earshot-engine` 用 flexaudio 采集电脑播放的声音或麦克风（Windows 是 WASAPI loopback，Mac 是 Core Audio process tap），输出 16 kHz 单声道；`earshot-cli listen` 实时识别。Mac 上打开系统声音采集正常（设备 48 kHz）。
- **流式识别**（2026-10-29）：`earshot-engine` 用 sherpa-onnx 跑内置的中英双语流式 Zipformer（encoder、joiner 用 int8，decoder 用 fp32），端点规则判定句末；`earshot-cli transcribe` 转写 WAV 文件并可试端点参数；集成测试真的识别 Mac 版的英语和中文测试对话。实测对话里的停顿不到 0.7 秒，字幕模式的句末停顿改为 0.5 秒。模型全大写的英文改回正常大小写。
- **开始做 Windows 版**（2026-10-29）：Rust 工作区和与平台无关的核心 crate `earshot-core`：段落（预览 / 定稿、id 不变）、句子端点参数（字幕 / 听写两套，换算成 sherpa-onnx 的规则）、100 毫秒切块、转写（译文只接受对应当时原文的那份，导出 SRT 和 Markdown）、翻译任务队列（有界、丢最旧）。17 个测试。GitHub Actions 在 Windows 上编译并跑测试。
