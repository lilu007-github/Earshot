# 开发记录：走过的弯路

按时间顺序记下试过但放弃的方案、踩过的坑，以及最后为什么这样做。

## 1. 需求从"翻译"改成"转写"

最开始说的是"实时翻译对话和声音"，项目文件夹也叫 `RealTimeTranslate`。讨论选项时才发现，真正要的是 Otter 那样的**实时转写**：说英语就打出英语，不翻译。项目随后改名 Earshot（"在听得见的范围内"）。

**教训**：动手前先用一句话把核心需求复述一遍，确认没理解错。

## 2. 电脑上已有的 Whisper 不适合实时

电脑上本来就有 OpenAI Whisper：Homebrew 装的 `openai-whisper`，加上 `~/.cache/whisper/` 里的 tiny、base、large-v3-turbo。看起来能直接用，但：

- 它是整段识别：音频录完才开始处理。要做实时只能每几秒切一段送进去，字幕会晚 2–5 秒，而且一段一段往外蹦。
- 它基于 PyTorch，在 Mac 上基本只能用 CPU。large-v3-turbo 跟不上实时；tiny、base 跟得上但不够准。

**结论**：实时预览用苹果自带的 SpeechAnalyzer（本机、逐词出字、免费），准确度靠后来加的 Parakeet 补。Whisper 没有用上。

## 3. 第一版"区分说话人"其实是区分声音来源

第一版按声音来源打标签：麦克风标 "Me"，电脑声音标 "Speaker"。以为这样就能分清自己和对方。

实际测试时，你用手机和 ChatGPT 语音对话，**你的声音和手机外放的 ChatGPT 都是从 Mac 麦克风进来的**，结果全部标成了 "Me"，整段对话挤在一段里。

**结论**：声音来源不等于说话人，必须按声音特征区分（diarization）。这才引入了 Sortformer。

## 4. 苹果识别的准确度不够

同一次测试里，ChatGPT 说的 "Sure, small talk" 被苹果识别成了 "Sure, small dog"。

**结论**：采用 Otter 式的两阶段方案，苹果只负责实时预览，定稿交给 Parakeet。合成音频测试中 Parakeet 一字不差，25 秒音频只用 0.1 秒。

## 5. 区分说话人：模型选型

用系统 `say` 合成了一段对话做测试：男声 Daniel 和女声 Samantha 交替说 6 句，共 25 秒。正确答案是两个人交替出现。FluidAudio 里几个流式模型的结果：

| 模型 | 结果 |
|---|---|
| Sortformer `default` | 男声有几段被拆成第三个人（spk2） |
| **Sortformer `balancedV2`** | **完全正确**：spk0 / spk1 交替，没有多余的人 |
| LS-EEND `callhome` | 几乎全标成同一个人 |
| LS-EEND `dihard3` | 碎成几十段，两人来回跳 |
| LS-EEND `ami` | 整段只有一个人 |

**结论**：用 Sortformer `balancedV2`。另外，单词级的标签还是会偶尔跳一下，所以加了平滑规则：夹在同一个人中间的单个词，归给前后那个人。

## 6. 句子交界处的重复和丢词

这是改动次数最多的地方，前后试了三种切法。

**第一版：每句前后各多取 0.25 秒音频。** 想法是别把边上的词切掉。结果前后两句的音频有重叠，词被读了两次：

```
COMMIT spk1: I'm here. Anything?          ← 把下一句的 "Anything" 读进来了
COMMIT spk1: Anything on your mind tonight?
COMMIT spk0: Not too much, just small.
COMMIT spk0: Small talk.                   ← "small" 重复
```

**第二版：照样多取音频，但按词的时间去重**，只保留时间落在这一句范围内、且晚于上一个已提交词的词。结果更糟，重复更多（"I'm" / "I'm"、"anything" / "anything"）。原因是 Parakeet 给的词时间在不同片段里有偏差，同一个词在两次识别里的时间对不上。

**第三版（最终）：相邻两句的音频不重叠，在句尾附近最安静的 20 ms 下刀。** 每个词只会出现在一个片段里；切在静音处，也不会把词劈成两半。13 句全对，没有重复和丢词。

**教训**：别依赖模型输出的时间做精确对齐。在输入端保证不重叠，比在输出端去重可靠得多。

## 7. 小修整里的连环坑

- **借用句尾标点**：Parakeet 处理短片段时常丢句号，于是借用苹果结果的句尾标点。结果出现了 "Not too much, just."：苹果把 "just" 分到了下一句，我们却把它的句号加到了 "just" 后面。改成只有两边最后一个词相同时才借。
- **句中大写**：一句话被切成两段时，接起来变成 "just Small talk."。加了 `continuing()`：前一段没有句尾标点时，把后一段开头改成小写（"I"、"I'm" 和全大写词除外）。
- **小写 "i"**：Parakeet 偶尔输出 "i it's"。先用正则 `\bi\b` 修，发现 `i'm` 匹配不上，因为 Swift Regex 默认按 Unicode 判断词边界，撇号算词的一部分。另外 Swift 5 语言模式不认 `/…/` 正则字面量，要写成 `#/…/#`。最后改成按空格拆词逐个判断，简单可靠。

## 8. 停止再开始，说话人会串

Sortformer 每次 Start 都从头开始，slot 0 不一定是上一轮的同一个人。最初说话人只用 `(source, slot)` 标识，第二轮的新人会被并到第一轮的 "Speaker 1" 里。加上 `run` 字段后，每轮的说话人各自编号。

## 9. 工具链：没有 Xcode

- **打包**：只有 Command Line Tools，没法用 `xcodebuild`。改用 SwiftPM 构建，`scripts/build.sh` 手工包成 `.app`，放进带权限说明的 Info.plist。没有这些说明，macOS 不会弹麦克风和系统音频的授权窗口。
- **签名**：钥匙串里没有开发者证书，只能临时签名，副作用是每次重新构建都可能要重新授权。
- **测试**：CLT 里没有 XCTest，只有 Swift Testing，而且 `Testing.framework` 不在默认搜索路径上，`swift test` 会报 "no such module 'Testing'"。`scripts/test.sh` 手动补上 `-F` 和 rpath。
- **SwiftUI 小坑**：`ToolbarItemGroup` 不能整体 `.disabled()`，要加在里面的每个控件上。

## 10. 测试脚本自己的 bug 差点误导判断

第一次单独测试苹果识别时，程序报 `_GenericObjCError.nilError` 崩溃，看起来像是 SpeechAnalyzer 或模型下载出了问题，还专门写了探测程序去查模型状态。最后发现是测试脚本自己的问题：`AVAudioFile.read(into:)` 读到文件末尾时会抛错，而循环条件写成了"读到空为止"。改成按 `framePosition < length` 判断后一切正常。

**教训**：结果不对时，先怀疑自己的测试工具。

## 11. 文档里的错误要及时改

最初以为 FluidAudio 的模型存在 `~/.cache/fluidaudio`（它的 README 是这么写的），也就这样写进了 `CLAUDE.md`。写这份文档时实际去查，发现在 `~/Library/Application Support/FluidAudio`，已经改正。

## 仍未解决

- 外放时麦克风会把电脑声音再录一遍，造成重复。目前只能戴耳机，见 [设计文档](DESIGN.md#已知限制)。
