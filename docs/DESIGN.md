# 设计文档

## 目标

做一个 Mac 上的英文实时转写工具，核心体验对标 Otter.ai：

1. 说话时立刻看到文字。
2. 文字准确，接近人工整理的水平。
3. 分清是谁在说。
4. 能转写电脑里播放的声音，不只是麦克风。

额外约束：全部本机运行，不需要 API key，不上传音频。

## Otter 是怎么做的（参考）

Otter 没有公开详细架构，公开信息加推断大致是：

```
拿到声音            →  上传云端      →  实时识别 + 区分说话人      →  会后处理
麦克风 / 系统声音      音频流式上传     自研多人长对话模型、声纹       校正全文、摘要、要点
或会议机器人入会
```

- 桌面版要求 macOS 12.3 以上，正是 ScreenCaptureKit 开始可用的版本，所以它很可能用这个接口抓系统声音。
- 实时字幕是"快模型先给个大概"，录完后再校正，这是这类产品的通用做法。

Earshot 照搬了这个结构，只是把每一层换成能在本机跑的方案。

## 整体架构

```
MicrophoneCapture ─┐                       ┌─ LiveTranscriber（苹果 SpeechAnalyzer）
                   ├─ AVAudioPCMBuffer ──→ │     → 灰色实时预览 + 句子边界
SystemAudioCapture ┘   每路一个             │
                       SourcePipeline      └─ PCMConverter → 16 kHz Float32
                                                 → SpeakerTracker（Sortformer 区分说话人，保留最近 2 分钟音频）

每当苹果给出一句定稿（带时间范围）：
  等区分说话人跟上 → 在句尾附近最安静处切一刀 → 这一段送 Parakeet 重新识别
  → 每个词按时间分给说话人 → 合并成段 → TranscriptStore → 界面 + 自动保存
```

### 两路声音各自独立

麦克风和电脑声音各有一条完整流程：各自的苹果识别、各自的 Sortformer、各自的说话人编号。说话人用 `SpeakerKey(run, source, slot)` 标识：

- `source`：麦克风上的 slot 0 和电脑声音上的 slot 0 是两个人。
- `run`：每次 Start 都重新做区分说话人，上一轮的 slot 0 和这一轮的 slot 0 也不一定是同一个人。

### 两阶段识别：快的预览 + 准的定稿

| 阶段 | 模型 | 作用 | 延迟 |
|---|---|---|---|
| 预览 | 苹果 SpeechAnalyzer（`timeIndexedProgressiveTranscription`） | 逐词出字；告诉我们每句话从哪开始、到哪结束 | 不到 1 秒 |
| 定稿 | Parakeet TDT 0.6B v2（英文版） | 重新识别这一句，给出每个词的时间 | 苹果定稿后约 0.5–1 秒 |

为什么不全用 Parakeet：它是整段识别模型，不能边说边出字。为什么不全用苹果：准确度不够，实测把 "small talk" 听成了 "small dog"。

### 区分说话人：Sortformer

NVIDIA 的端到端流式模型，直接输出每 80 ms 里 4 个"说话人槽位"各自在说话的概率，不需要先切段再聚类。用的是 FluidAudio 的 `SortformerConfig.balancedV2`，延迟约 1 秒。

选型时用同一段男女对话比较过几个模型，结果见 [开发记录](LESSONS.md#5-区分说话人模型选型)。

### 定稿：怎么把一句话切出来

这是最容易出错的地方，见 [开发记录](LESSONS.md#6-句子交界处的重复和丢词)。最终方案：

1. 苹果给出一句定稿和它的时间范围 `[start, end]`。
2. 等 Sortformer 确认到 `end + 0.5 秒`，最多等 3 秒。
3. 在 `[end − 0.15, end + 0.5]` 里找能量最低的 20 ms，作为切点。
4. 这一句的音频是 `[上一句的切点, 这次的切点]`，**相邻两句的音频不重叠**，所以不会有词被读两次。开头最多往前多取 2 秒，以防苹果把第一个词切掉。
5. Parakeet 识别这一段，得到带时间的子词，拼成词。
6. 每个词取中间时刻，看落在哪个说话人的区间里；不在任何区间就找 1 秒内最近的；还没有就继承前后的词。夹在同一个人中间的单个词视为误判，归给前后那个人。
7. 连续同一说话人的词合成一段。

定稿后还有几处文字修整（都在 `SentenceAligner`）：

- 句尾缺标点、并且最后一个词和苹果的一样时，借用苹果的句尾标点。
- 单独的小写 `i` / `i'm` 改成大写。
- 一句话被切成两段时（"just" + "Small talk."），接上时把第二段开头改成小写。

### 抓电脑声音：Core Audio process tap

用 macOS 14.2 起提供的 `CATapDescription` + `AudioHardwareCreateProcessTap`，建一个私有的聚合设备，在它的 IO 回调里拿到所有进程混合后的声音。

没用 ScreenCaptureKit 的原因：它要"屏幕录制"权限，看起来像在录屏，用户会紧张；macOS 15 以后还会定期弹窗重新确认。process tap 只要"系统音频录制"权限，只录声音。

### 保存

- 每份转写 `TranscriptSession` 是一个 JSON 文件，存在 `~/Library/Application Support/Earshot/Transcripts/<id>.json`。
- 每次定稿或改名后 1 秒存一次，停止、切换、新建时立即存。空的转写不存。
- 打开旧转写再 Start 会接着往下录（`runs` 加一，说话人重新编号）。

### 精简模式

纯规则实现（`TextCleaner`），只改显示，不改保存的原文：

- 删掉 um、uh、er、ah、hmm、mm 等语气词，被删词上的句尾标点和开引号转给相邻的词。
- 合并紧挨着的重复，最长 3 个词的短语；隔着句号、问号的重复不合并（"Hello? Hello?" 是故意的）；`had had`、`that that`、`bye bye` 不合并。
- 句首字母大写。

规则处理不了改口（"I it's"）和口头禅（like、you know）。

### 工程

- 只有 Command Line Tools，没有 Xcode：用 SwiftPM 构建可执行文件，`scripts/build.sh` 包成 `.app`（放进 Info.plist 里的权限说明），再做临时签名。
- 测试用 Swift Testing。CLT 里的 Testing.framework 不在默认搜索路径上，`scripts/test.sh` 负责补上。
- 能单独测试的逻辑都放成纯函数（`SentenceAligner`、`TextCleaner`），涉及模型的部分用集成测试覆盖。

## 已知限制

- **外放时重复**：扬声器的声音被麦克风录到，同一句话出现在"麦克风"和"电脑声音"两边。现在只能戴耳机。
- **说话人跨轮次不连续**：每次 Start 重新编号，改过的名字不会自动沿用。
- **最多 4 个说话人**：这是 Sortformer 的上限。
- **只支持英文**：苹果识别设为 en-US，Parakeet v2 是英文模型。
- **定稿比预览晚约 1–2 秒**：Sortformer 自身有约 1 秒延迟。
- **临时签名**：每次重新构建，macOS 可能重新要权限。

## 以后可以做

- 回声消除，或在两路声音之间去重，解决外放重复。
- 用 Claude 生成摘要、要点，润色精简版（处理改口、口头禅）。
- 跨轮次、跨转写记住说话人（声纹登记，FluidAudio 支持 `enrollSpeaker`）。
- 导出 Markdown / 字幕文件，搜索历史转写。
