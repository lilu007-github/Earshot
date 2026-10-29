# Earshot for Windows 设计

**中文** | [English](DESIGN.en.md)

## 目标

和 Mac 版一样：全部在本机，音频和文字不上传。第一个里程碑只做"看外语视频出双语字幕"（Mac 版的 Hibiki），因为这是 Windows 用户问得最多的，也是 Mac 版已经验证过的产品形态。

## 为什么是 Rust 核心加 Tauri

Mac 版几乎每一层都靠苹果的系统能力（语音识别、翻译、本机大模型、Core ML），Windows 上没有对应物，所以核心要重写：识别用 sherpa-onnx（ONNX Runtime，CPU 够用），翻译用 CTranslate2 跑 Opus-MT，采集用 flexaudio 的 WASAPI loopback。这三个库都有 Rust 绑定，而且都能在 Mac 上编译运行，所以可以在开发用的 Mac 上写、测，再由 GitHub Actions 在 Windows 上编译验证。界面用 Tauri 2：Rust 直接驱动一个透明、点击穿透的字幕窗和一个设置窗，不需要再学一套 UI 框架。

## 核心 crate 的边界

`earshot-core` 不依赖任何音频库、模型库或窗口库，只有纯逻辑：段落怎么从预览变成定稿、一句话什么时候结束、音频怎么切块、转写怎么存和导出、翻译请求怎么排队。它的测试在任何机器上几秒跑完；识别器和翻译器只是两个 trait（`Recognizer`、`Translator`），由 `engine` crate 实现，测试里用脚本化的假实现。

**译文只接受对应当时原文的那份**：预览每 100 毫秒整句改写一次，翻译回来时原文可能已经变了，所以每个翻译任务记下当时的原文，`Transcript::set_translation` 对不上就丢掉（Mac 版 `translationSource` 的同一思路）。

**句子端点**：定稿才翻译，所以一句话的最长时长就是译文滞后的上界。字幕模式停顿 0.5 秒、最长 8 秒（先定的 0.7 秒在测试对话上一次也没触发，每句都是被 8 秒上限切开的，对话里换气的停顿多在半秒上下）；听写模式 1.2 秒、20 秒。sherpa-onnx 的 Rust 配置三条规则默认全是 0，只开开关不设阈值会"能出字永不切分"，所以 `recognizer_rules` 三条都给值，集成测试要断言端点确实触发。

## 识别：sherpa-onnx 流式 Zipformer

`earshot-engine` 的 `StreamingRecognizer` 实现 `Recognizer`：每 100 毫秒一块喂给 sherpa-onnx 的 `OnlineRecognizer`，`is_ready` 就解码，解码后问 `is_endpoint`，是就把当前文字作为定稿交出去并 `reset`，否则当前文字作为预览（文字没变就不重复发）。时间按喂进去的采样数算。内置模型是 k2-fsa 的小号中英双语流式 Zipformer（2023-02-16，Apache-2.0）：encoder 和 joiner 用 int8（体积三分之一，准确率几乎不变），decoder 保持 fp32（量化对它伤害不成比例），`StreamingModelFiles::discover` 按文件名挑。模型不进仓库，`earshot-cli fetch-models` 下载到用户缓存目录，`models_dir` 由 `EARSHOT_MODEL_DIR` 覆盖。这个模型把英文全写成大写，`text::restore_case` 改回句首大写。Mac 上 25 秒的对话 1.3 秒识别完，所以实时字幕的延迟主要来自句末判定，不是计算。

## 第二遍：SenseVoice 重读每一句

小号流式 Zipformer 够快但不够准（“what's up”听成“Wants up”），而且只认中英。所以照搬 Mac 版的两段式：流式模型负责预览和句末判定，句子一结束，`TwoStageRecognizer` 把这句的音频（按定稿的起止毫秒从最近 60 秒的缓冲里切出）交给 SenseVoiceSmall（sherpa-onnx 的离线识别器，int8，`use_itn` 开着所以有标点和数字）重读，定稿的文字换成它的；它什么都没听到时保留流式结果。实测五段测试音频：英语成了带标点的句子，中文有标点，日、韩、粤都对了（流式模型对这三种语言只能当作中英乱猜，但它的端点照样能用）。代价是每句多一次离线识别，Mac 上 25 秒对话从 1.3 秒变 4 秒，仍远快于实时；句子被 8 秒上限切在词中间时，重读会丢掉半个词，这是端点规则的问题，以后可以在上限切分处留一点重叠。SenseVoice 的许可和 Mac 版相同（FunASR Model Open Source License，须署名）。翻译方向按文字判断（`text::script`）：日语、韩语没有翻译模型，先不翻。

## 字幕文件：解码、识别、翻译、写文件

`subtitles::make` 是离线的一条路：`media::decode_to_16k_mono` 用 symphonia 读容器、解码第一条音轨（视频通常是 MP4/AAC 或 MKV），声道取平均，rubato 的 FFT 重采样到 16 kHz（先补一块静音把滤波器的延迟吐出来，再把延迟那段扔掉，不然每个文件开头少几毫秒、总长也不对）；然后和实时一样 100 毫秒一块喂两段式识别器；再按每句文字的书写系统判断要不要翻译（目标是中文就翻英文句子，反之亦然；日语、韩语没有模型，原样留着）；最后按 Mac 版 Hibiki 的命名写文件（`subtitle_files::names`）：`视频名.<目标>.srt` 只有译文，`视频名.<原语言>-<目标>.srt` 原文在上译文在下，视频本来就是目标语言时只写一个、内容是原文。原语言取整篇文字的主要书写系统。测试用 Mac 版的 MP4 测试视频真的走一遍。界面里“选择视频文件”走 Tauri 的 dialog 插件拿到路径（网页自己的文件选择拿不到路径），`make_subtitles` 命令在一个线程上逐个处理，进度和结果以 `subtitles` 事件回到控制窗；插件的权限写在 `capabilities/default.json`，有了这个文件就得把核心 API 的权限也写上。

## 采集：flexaudio

`earshot-engine::capture::Capture::start` 用 flexaudio 打开一路源（`SystemLoopback` 排除自己的进程，或 `Mic`），要求输出 16 kHz 单声道，库负责重采样。一个工作线程轮询 `poll_chunk`，每块原样交给调用方的回调（调用方只该把它塞进队列，识别在别的线程做），没数据时查 `terminal_error`（静默空转会让"采集挂了"和"暂时没声音"看起来一样），再歇 5 毫秒。库的事件里挑出两类通知：权限被拒，和"源在出声却全是静音"（Windows 和 Mac 上权限被拒都可能表现为后者，Mac 版设计文档"被拒绝的权限看起来和没声音一样"有详述）。`Capture` 一 drop 就停。选 flexaudio 而不是 cpal，是因为主场景是抓电脑声音，cpal 做不到，用户得装虚拟声卡。

## 翻译：CTranslate2 跑 Opus-MT

Helsinki-NLP 的 Opus-MT 中英、英中两个 Marian 模型，用 CTranslate2 的转换器转成 int8（每个方向 82 MB），`scripts/convert-mt-models.py` 一次做完，顺便把 Marian 的两个 SentencePiece 词表导成 HF 的 tokenizer.json，因为 ct2rs 的 `sentencepiece` 功能会和 sherpa-onnx 静态库里的 darts-clone 符号冲突（AudioScript 记下的坑），只能用 `tokenizers`。`MarianTokenizer` 用源词表编码并追加 `</s>`（Marian 要靠它知道句子在哪结束），用目标词表解码。方向按句子的文字定（`text::is_mostly_chinese`），所以中英混说也能各翻各的。翻译在一个启动时就建好的线程上跑（`translation::spawn_worker`），从有界队列取任务；Windows 上 CTranslate2 / MKL 初始化之后再建线程可能卡在加载器锁，所以线程必须先建。为什么选 CTranslate2：sherpa-onnx 静态链接了 ONNX Runtime，同一个程序里不能再塞第二份，CTranslate2 自带运行时。Mac 上用 Accelerate + ruy；Windows 先只用 ruy，MKL 更快但要下载大库，等真机测了速度再说。

## 模型的下载

模型不进安装包。识别模型在 k2-fsa 的 GitHub 发布页（`download::streaming_model_url`），压缩包解开 500 MB，程序只用四个文件（60 MB），所以 `download::install` 把 HTTP 响应流式送进 bzip2 和 tar，边解边挑（`is_wanted`），其余直接丢，先写进 `<模型名>.downloading` 临时目录，四个文件齐了再改名，所以半截下载不会留下假模型。进度按收到的字节回报，界面每 1 MB 刷新一次。翻译模型是自己转换的，放在发布仓库（`lilu007-github/Earshot-releases`）的 `models-mt-1` 发布里（不标为最新版本，免得 Mac 版的更新检查读到它），每个是整个文件夹的 .tar.gz，`download::install_gzip` 全部解出来，同时把整条下载流过一遍 SHA-256（解包结束后把流读到底，不然校验的不是整个文件），和 `models::TRANSLATION_MODELS` 里写死的值对不上就删掉已解出的目录并报错，用户再试一次。缺翻译模型时程序照常识别，状态栏说明翻译不可用。

## 界面：Tauri 2，两个窗口

`earshot-app` 是 Tauri 2 程序，不用 Node 工具链：页面是纯 HTML / JS，通过 `withGlobalTauri` 用全局 API 调 Rust 的命令、收事件。两个窗口在 `tauri.conf.json` 里声明：`main` 是控制窗；`overlay` 是字幕窗，透明、无边框、置顶、不进任务栏、不抢焦点。Rust 侧真相源是 `session::Session`：`start` 开采集线程（flexaudio）→ 100 毫秒块经通道给识别线程 → 识别线程把段落写进 `Transcript`，定稿塞进翻译队列 → 每次变化把最新 4 句和状态行打包成 `Snapshot`，以 `snapshot` 事件发给两个窗口（预览每秒最多十次，定稿立刻发）。翻译线程在程序启动时就建好并预热（Windows 上 CTranslate2 初始化之后再建线程可能卡在加载器锁），翻译回来经 `set_translation` 核对原文再发快照。字幕窗显示最新几句（默认两句），预览暗一点，译文比原文大；样式（字号、是否显示原文、底色、句数）在控制窗里调，存在它的 localStorage，改动即以 `style` 事件广播，字幕窗打开时发 `style-wanted` 讨一份；按住背景拖动（`startDragging`）；"锁定字幕"调 `set_ignore_cursor_events`，点击穿到下面的视频。字幕窗盖住别的程序的全屏窗这件事在 Windows 上靠 `alwaysOnTop` 就够（独占全屏游戏除外），Mac 上开发时能看到窗口即可。模型在启动时后台加载，第一次"开始"不用等。 托盘（`install_tray`）是窗口之外的入口：开始 / 停止、找回控制窗、显示 / 隐藏字幕、退出；控制窗的关闭按钮被拦下（`CloseRequested` → `prevent_close` + `hide`），否则关窗就等于退出，看视频时没人想留着一个窗口；真正退出只有托盘的 Quit。

## 还没做的

识别模型的下载也加校验（k2-fsa 的发布没有公布 SHA-256，得自己算一次写进去）；全局快捷键、开机自启；字幕样式设置；给视频文件生成字幕文件；安装包与自动更新；Tauri 界面；模型校验；Windows 安装包和自动更新。
