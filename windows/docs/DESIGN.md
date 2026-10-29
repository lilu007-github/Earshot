# Earshot for Windows 设计

**中文** | [English](DESIGN.en.md)

## 目标

和 Mac 版一样：全部在本机，音频和文字不上传。第一个里程碑只做"看外语视频出双语字幕"（Mac 版的 Hibiki），因为这是 Windows 用户问得最多的，也是 Mac 版已经验证过的产品形态。

## 为什么是 Rust 核心加 Tauri

Mac 版几乎每一层都靠苹果的系统能力（语音识别、翻译、本机大模型、Core ML），Windows 上没有对应物，所以核心要重写：识别用 sherpa-onnx（ONNX Runtime，CPU 够用），翻译用 CTranslate2 跑 Opus-MT，采集用 flexaudio 的 WASAPI loopback。这三个库都有 Rust 绑定，而且都能在 Mac 上编译运行，所以可以在开发用的 Mac 上写、测，再由 GitHub Actions 在 Windows 上编译验证。界面用 Tauri 2：Rust 直接驱动一个透明、点击穿透的字幕窗和一个设置窗，不需要再学一套 UI 框架。

## 核心 crate 的边界

`earshot-core` 不依赖任何音频库、模型库或窗口库，只有纯逻辑：段落怎么从预览变成定稿、一句话什么时候结束、音频怎么切块、转写怎么存和导出、翻译请求怎么排队。它的测试在任何机器上几秒跑完；识别器和翻译器只是两个 trait（`Recognizer`、`Translator`），由 `engine` crate 实现，测试里用脚本化的假实现。

**译文只接受对应当时原文的那份**：预览每 100 毫秒整句改写一次，翻译回来时原文可能已经变了，所以每个翻译任务记下当时的原文，`Transcript::set_translation` 对不上就丢掉（Mac 版 `translationSource` 的同一思路）。

**句子端点**：定稿才翻译，所以一句话的最长时长就是译文滞后的上界。字幕模式停顿 0.7 秒、最长 8 秒；听写模式 1.2 秒、20 秒。sherpa-onnx 的 Rust 配置三条规则默认全是 0，只开开关不设阈值会"能出字永不切分"，所以 `recognizer_rules` 三条都给值，集成测试要断言端点确实触发。

## 还没做的

识别、翻译、采集的 engine crate；命令行；Tauri 界面；模型下载与校验；Windows 安装包和自动更新。
