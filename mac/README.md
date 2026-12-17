# Earshot

**中文** | [English](README.en.md)

> 这是 Mac 版，代码都在仓库的 `mac/` 目录里。仓库总览（包括 Windows 版）见[上一级的 README](../README.md#中文)。

在 Mac 上实时把英语、日语、中文、韩语、粤语对话转成文字，分清是谁在说话，并翻译成你需要的语言。思路参考 [Otter.ai](https://otter.ai)，但全部在本机运行：音频、文字都不上传，也不需要任何账号或 API key（唯一的例外是可选的 AI 功能：润色翻译、写摘要和回答问题，默认关闭）。

## 功能一览

**实时转写**
- 同时转写**麦克风**（面对面对话）和**电脑播放的声音**（Zoom、YouTube、手机外放等），电脑声音也可以只录某一个程序。
- 边说边出灰色预览，每句话说完约 1 秒定稿：预览用苹果的语音识别，定稿用 NVIDIA Parakeet（英语、日语）或 SenseVoice（中文、粤语）重新识别，更准；韩语用苹果自己的定稿，实测比 SenseVoice 准。
- **英语、日语、中文、韩语、粤语**，或 **Automatic**：每句话自动判断语言（分得清粤语和普通话），一次录音里混着说也行。翻译可以译成中文、英语或日语。手动选了中文、韩语或粤语却一直听到别的语言时，状态栏会提醒改选那种语言或自动识别。
- **区分说话人**：按声音特征标出 Speaker 1、2……，可以改名、合并；登记自己的声音后，你说的话每次都标成"我"。
- **按声音认人**：给说话人改过一次名字，以后录音时会自动认出这个人（只存声纹，不存录音）。
- **谁说了多少**：转写上方显示每个人说话时间的占比和时间轴（谁在什么时候说话，点一下跳过去）；点占比条看**说话统计**：发言次数、字数、最长一次、提问次数、口头禅（um、えーと、嗯）频率——练口语时很有用。
- **暂停 / 继续**：暂停期间不转写也不录音，继续后说话人编号不变。
- **自定义词汇**：总被识别错的人名、术语（"lou lee" → "Lu Li"），定稿时自动改正，也能一键改正已有的转写。在转写里右键一段，选"总是改正一个词…"，就能直接添加，不用去设置里。
- **精简模式**：隐藏 um、uh、えーと、嗯 和 "you you you" 这类重复，原文照样保留。

**翻译和字幕**
- 每段下面显示**翻译**（默认中文，也可以选英语、日语），灰字预览也会实时翻译。用苹果本机翻译，不联网。
- **用 Claude 或 ChatGPT 润色翻译**（可选，默认关闭）：每段话说完连同前文发给 AI，换成更通顺、人名术语前后一致的译文；摘要和问 AI 也可以改用它（不需要 Apple Intelligence，长转写一次读完）。可以用 Anthropic API key，也可以直接用你的 **Claude 订阅或 ChatGPT 订阅**：Earshot 调用本机已登录的 Claude Code 或 Codex 命令行工具，不需要 API key、不额外花钱（每次请求慢几秒，占订阅额度）。
- **浮动录音条**：录音时右上角浮一个小条，显示时长，能暂停、继续、停止、打开 Earshot，不用切回窗口，也不抢通话窗口的焦点；暂停时时长不走。共享屏幕、录屏和截图时它不出现，对方看不到。设置 → 通用里可以关掉。
- **悬浮字幕**：像视频自带字幕一样浮在最上层，不抢焦点，看网页视频时视频不会暂停；认出的说话人会显示名字，还可以保留前一两句（暗一点），漏听了也能补上。没人说话时最后一句读完就消失，不会一直挂着。菜单栏里"锁定字幕"后点击会穿过字幕落到视频上（比如播放器的控制条），在菜单栏、设置 → 字幕 或 Hibiki 里解锁。共享屏幕、录屏和截图时字幕默认不出现，开会共享屏幕对方看不到；要让它出现，在设置 → 字幕 或 Hibiki 里打开"共享屏幕时显示字幕"。
- **说给会议听**：把你说的话翻译后说进虚拟麦克风（BlackHole），Zoom、FaceTime、微信等里的对方听到译文。等你一句话说完再整句翻译、整句说，用本机的 Kokoro 自然语音（英语、普通话、日语，可选女声或男声），说完后约 3 秒对方听到。你说的已经是对方听的语言时，对方直接听到你本人的声音。录音中也能随时开关，打到一半才需要翻译也行。打电话时可以先点菜单里的"播放开场说明"，用对方的语言告诉对方你是真人、在用实时翻译、会晚几秒，并告知通话会被转写和录音（华盛顿州、加州等地要求通话各方都知道）；不想留通话录音可以关掉"保存通话录音"，只留文字；再打开"同时送出我的原声"，你说话时对方能听到你的声音，不会以为断线。不方便看屏幕时（比如走动），可以打开"把对方的话用中文念给我听"：对方说的话翻译后在你的耳机里念出来；默认关，因为看字幕大约快 3 秒。对方外放时麦克风听到的 Earshot 自己念的译文会自动忽略，不会被当成新的话再翻译一遍。

**会议**
- **会议提醒**：Zoom、Teams、FaceTime、腾讯会议、微信等开始通话时，弹出不抢焦点的小提示，一点就开始转写；会议结束时提示停止。
- **日历**（可选）：转写自动用日历里正在进行的会议命名，受邀的人列为说话人名字的选项。
- **自动停止**：状态栏显示已录时长和麦克风、电脑声音的音量条（看得出有没有在收音）；15 分钟没人说话就自动停止并保存（可以改成 5–60 分钟或从不），会后忘了停也不怕。
- **收不到电脑声音时说明原因**：别的程序在出声、Earshot 却一直一点也收不到（多半是没给"系统音频录制"权限），状态栏会提示并给出打开隐私设置的按钮；首次设置向导里也能放着声音"再检查一次"。
- **全局快捷键**（都可以改）：⌃⌥E 开始/停止，⌃⌥S 字幕，⌃⌥H 把刚说的那段标为重点。
- **菜单栏**：不用切回 Earshot 就能开始、停止、换语言、开关翻译和字幕。可以隐藏程序坞图标、登录时自动打开。
- **链接控制**：`earshot://start`、`stop`、`toggle`、`pause`、`highlight`、`subtitles`、`note?text=…`，可以在快捷指令、Raycast、Alfred、Stream Deck 或终端（`open earshot://start`）里用。控制录音的 start、stop、toggle、pause、note 要先在设置 → 通用里打开"允许链接控制录音"（默认关，因为任何网页也能打开这些链接）；note 最多 1000 字。

**整理和回顾**
- **回放和朗读**：点任意一段的时间戳，从那里播放当时的原声；右键可以用系统语音朗读原文或译文（稍慢，适合跟读）。导出菜单里的"录音"把麦克风和电脑声音（比如电话的两边）混成一个 .m4a 文件，方便留档或发给别人。
- **编辑**：改正文字、拆分或合并段落、改说话人、删除段落、标记重点、重命名转写，都可以 ⌘Z 撤销、⇧⌘Z 重做。
- **笔记**：录音时在右侧面板记自己的笔记，和转写一起保存、导出、搜索，摘要和问 AI 也会参考。
- **摘要**：概述、要点、待办事项、生词，10 分钟以上的录音还有**章节**（点标题跳过去），用 macOS 自带的本机大模型生成，可以选会议、课堂、访谈等类型；停止录音或导入完成后自动生成（可以关掉）。摘要默认折叠，只显示前两行，点一下展开。
- **问所有转写**（⌥⌘A）：不限于当前这份，直接问"上周哪次会议说过预算？""我答应过要做哪些事？"，从所有转写里找出相关内容来回答，注明出自哪份转写、什么时间，点来源就能打开。
- **生词本**（⌥⌘V）：所有摘要里的生词汇总在一起，附上听到它的那句话，可以搜索，导出 CSV 做 Anki 单词卡。
- **问 AI**：就转写提问（"会议改到星期几？"），只依据说过的内容回答并注明时间；开会走神了点"我错过了什么？"，总结最近 5 分钟。
- **搜索**：在所有转写的原文、译文、笔记、摘要和说话人里搜索；⌘G / ⇧⌘G 在当前转写里逐个跳到结果。
- **导入文件**：把音频或视频拖进窗口（或 ⌘O）离线转写，一次可以拖多个，依次转写。
- **从链接转写**：贴 YouTube 等视频链接（⇧⌘O，或把链接拖进窗口），只下载音频在本机转写、翻译，可以回放，也能导出双语字幕。需要 yt-dlp（`brew install yt-dlp`）。
- **导出和分享**：Markdown 笔记、Word 文档、PDF、SRT / WebVTT 字幕（原文、译文或双语）、纯文本，转写的是视频文件时还能导出字幕画进画面的视频（投屏到电视也看得到）；也可以通过隔空投送、邮件、备忘录分享。
- **自动同步到笔记文件夹**：选一个文件夹（比如 Obsidian 库、iCloud 云盘），每份转写自动存成一个 Markdown 文件（开头带 Obsidian 能筛选的属性：标题、日期、分钟数、语言、说话人、来源链接），录音停止、写好摘要、编辑、改名、删除时都会跟着更新。

**界面**：中文、英文和日文界面（跟随系统，也可以只给 Earshot 选一种；日文是机器初译，待母语者校对），设置窗口（⌘,），首次启动欢迎页。

## Hibiki 同声字幕（简易版）

只做一件事：**看外语视频，出字幕**。视频语言默认自动识别（英语、日语、普通话、韩语、粤语），也可以手动指定；字幕默认中文，也可以选英语或日语。和 Earshot 是同一份代码打包出来的另一个 App（`build/Hibiki.app`，中文系统里显示为"同声字幕"），界面只有一个窗口：

- **边看边翻译**：点"开始字幕"，在任何程序里播放视频，字幕（可选上方显示原文）就浮在最上层，不抢焦点。可以只录某一个程序（比如浏览器）的声音。
- **字幕文件**：把视频文件拖进窗口（或点"选择视频文件"，可以多选排队），每个视频旁边生成按语言命名的字幕文件，比如日语视频出中文字幕得到 `视频名.zh.srt`（中文）和 `视频名.ja-zh.srt`（日中双语），英语视频得到 `.zh.srt` 和 `.en-zh.srt`；视频本来就是字幕语言时只生成一个。IINA、VLC 等播放器会自动加载；视频所在文件夹写不进去时存到"下载"。用时大约是视频长度的十分之一。勾上"另存一份字幕在画面里的视频"，还会多做一个 `视频名.zh-subtitled.mp4`，字幕画在画面里，用 QuickTime、Safari 隔空播放到电视（它们不传字幕文件）也看得到；要重新编码，多花大约视频长度的六分之一（一小时的视频约 10 分钟），字幕也不能关掉。

它的设置、转写和 Earshot 分开保存，模型共用、不会重复下载。不过每个程序第一次用某个模型时，macOS 要为神经网络引擎编译一次（编译结果按程序分开存，约 0.5 GB），所以 Hibiki 第一次开始会多等一会。会议、笔记、摘要、认人这些功能都不在简易版里。

## 系统要求

- macOS 26（Tahoe）或更新，Apple Silicon；摘要和问 AI 需要开启 Apple Intelligence，或者在设置 → AI 里改用 Claude / ChatGPT。
- 构建需要 Swift 6 工具链（Xcode 或 Command Line Tools 都行）。
- 模型在第一次用到时下载，存在 `~/Library/Application Support/FluidAudio`，可以在 设置 → 模型与存储 里查看和删除。下载来源默认"自动"：这台 Mac 的地区设为中国大陆时用镜像 hf-mirror.com，其他地方用 Hugging Face，一个失败会自动换另一个：

  | 模型 | 大小 | 什么时候下载 |
  |---|---|---|
  | Sortformer（区分说话人，所有语言共用） | 约 250 MB | 第一次开始录音 |
  | WeSpeaker（按声音认人） | 约 13 MB | 第一次给说话人改名 |
  | Kokoro（说给会议听的自然语音，存在 `~/.cache/fluidaudio`） | 约 700 MB（含几种语言的语音包） | 第一次打开"说给会议听"开始录音 |
  | Parakeet 英语 | 约 450 MB | 第一次用英语 |
  | Parakeet 日语 | 约 610 MB | 第一次用日语 |
  | SenseVoice（中文、韩语、粤语，以及自动识别语言） | 约 460 MB | 第一次用这几种语言或"Automatic" |

- 苹果的语音识别和翻译语言包由系统管理；翻译需要在"系统设置 → 通用 → 语言与地区 → 翻译语言"里下载相应语言。
- "从链接转写"需要 yt-dlp（`brew install yt-dlp`，它会用到 ffmpeg）。
- "说给会议听"需要安装 BlackHole：在说给会议听菜单里点"安装 BlackHole"，Earshot 下载官方安装包（先从 Earshot 的发布页，再从开发者官网）并直接安装，只需输一次电脑密码（也可以 `brew install blackhole-2ch`），装完看不到就**重启 Mac**；再在会议软件里把麦克风选成 BlackHole。微信这类没有麦克风设置的程序，打开说给会议听菜单里的"设为系统麦克风"：说给会议听期间系统麦克风自动换成 BlackHole（AirPods 中途连上也会换回来），结束后换回你原来的麦克风；Earshot 的麦克风设成"自动"时不会选虚拟设备，照样用 Mac 自带的麦克风听你说话。

## 联网清单

Earshot 只在下面这些时候联网。**声音从不离开这台 Mac**，没有统计、没有埋点、没有崩溃上报，也没有我们自己的服务器。

| 什么 | 连到哪里 | 什么时候 | 发出去什么 |
|---|---|---|---|
| 下载识别、区分说话人、语音模型 | `huggingface.co`，中国大陆用 `hf-mirror.com` | 第一次用到某种语言或功能，下完就不再连 | 只是下载文件 |
| 苹果的语音识别和翻译语言包 | 苹果的服务器，由 macOS 自己下载 | 第一次用到某种语言 | 由系统处理 |
| 检查更新 | `github.com`（`lilu007-github/Earshot-releases` 的 `latest.json`） | 最多一天一次；设置 → 通用 →"自动检查更新"可以关 | 普通的下载请求 |
| 安装 BlackHole | 先 `github.com`（Earshot 发布页的镜像），再 `existential.audio` | 只在你点"安装 BlackHole"时 | 只是下载文件，装前核对 SHA-256 |
| 用 Claude 润色翻译、摘要、问答（可选，默认关） | `api.anthropic.com` | 只在设置 → AI 里打开以后 | 转写文字 |
| 用 Claude Code / Codex 订阅（可选，默认关） | 这两个命令行工具自己连 Anthropic / OpenAI | 只在设置 → AI 里选了以后 | 转写文字 |
| 从链接转写 | 视频所在的网站（通过 yt-dlp） | 只在你粘贴链接时 | 那个链接 |

翻译用的是苹果的本机翻译，摘要默认用本机的 Apple 智能，都不联网。

## 构建与运行

```sh
cd mac                      # 在仓库根目录下；以下命令都在 mac/ 里运行
./scripts/setup-signing.sh  # 只需运行一次：创建本地签名证书
./scripts/build.sh          # 生成 build/Earshot.app 和 build/Hibiki.app
open build/Earshot.app
open build/Hibiki.app       # 简易版
```

第一次开始录音时，macOS 会要**麦克风**和**系统音频录制**两项权限。`setup-signing.sh` 建一个只给 Earshot 用的自签名证书（放在单独的钥匙串 `~/Library/Keychains/earshot-signing.keychain-db` 里），之后每次构建都用它签名，macOS 就会一直记住授权；没运行过这个脚本时，`build.sh` 退回临时签名，每次重新构建都可能要重新授权。

## 打包和分发

```sh
./scripts/make-dmg.sh --build   # 构建并生成 build/Earshot-<版本>.dmg 和 build/Hibiki-<版本>.dmg
```

程序里的符号表（函数和类型名）打包时会剥掉，反编译出来更难读；`build/Earshot.dSYM` 保留它们，用来看崩溃报告。两个程序各一个 DMG，可以只发需要的那个。每个 DMG 里有程序、"应用程序"的快捷方式、[安装说明](docs/INSTALL.md)（`安装说明.txt`）和第三方许可声明（`Third-Party Notices.txt`，程序的帮助菜单里也能打开）。用到的库和模型多数要求注明来源，新加模型或库时要同时更新 `Resources/ThirdPartyNotices.txt`。模型不放进安装包，第一次用到时下载（两个程序共用），所以 DMG 很小。程序用的是本地签名，别的 Mac 不信任这个证书：对方第一次打开时要在"系统设置 → 隐私与安全性"里点"仍要打开"（安装说明里写了步骤）。要双击直接打开、没有警告，需要苹果开发者账号（每年 99 美元）的 Developer ID 签名和公证。脚本已经准备好，有了证书后这样打包：

```sh
# 只需一次：把公证用的账号存进钥匙串（密码是 appleid.apple.com 里生成的 App 专用密码）
xcrun notarytool store-credentials earshot --apple-id <Apple ID> --team-id <团队 ID> --password <App 专用密码>

EARSHOT_DEVELOPER_ID="Developer ID Application: <名字> (<团队 ID>)" EARSHOT_NOTARY_PROFILE=earshot ./scripts/make-dmg.sh --build
```

这样签名会打开强化运行时（hardened runtime），声明麦克风和日历权限（`Resources/Earshot.entitlements`），每个 DMG 提交苹果公证（几分钟），再把结果钉进 DMG。这个流程还没有用真证书跑过：第一次要实测录音、日历、调用 Claude Code 等是否正常。

发给内测用户的新版本可以放到公开的发布仓库（只放安装包，源代码仍在私有仓库）：

```sh
gh repo create lilu007-github/Earshot-releases --public   # 只需一次
./scripts/make-dmg.sh --build && ./scripts/publish-release.sh
```

已经装了 Earshot 的人每天会检查一次（读发布里的 `latest.json`），有新版就在窗口底部提示下载；帮助菜单里也能手动"检查更新"，设置 → 通用里可以关掉。发布仓库还没建时，检查只是什么也找不到。

## 使用

**录音**

| 操作 | 说明 |
|---|---|
| 开始 / 停止（工具栏最左边的蓝色按钮；空格键；任何程序里 ⌃⌥E） | 开始或停止转写 |
| 工具栏 | 按钮下面默认显示名字（每次打开都是，除非你右键改过）；窗口窄时放不下的收进"»"；右键工具栏可以改成只显示图标、调整按钮顺序 |
| 暂停 / 继续 | 录音中出现；暂停期间不转写也不录音，继续后说话人编号不变 |
| 🌐 语言 | Automatic（逐句识别，状态栏显示检测到的语言；"自动识别的语言"里勾选在哪几种里选，默认系统语言和英语）、English、日本語、中文、한국어（韩语）、粵語（粤语） |
| 🎤 麦克风按钮 | 点按开关（录音中也能开关，只剩这一路时不能关）；小箭头菜单里选麦克风（录音中也能换，比如打电话中途戴上 AirPods）、设置我的声音、去除扬声器回声 |
| 🔊 电脑声音按钮 | 点按开关（录音中也能开关，只剩这一路时不能关）；小箭头菜单里选"所有程序"或只录某一个程序（如只录 Zoom，避开音乐和通知音；录音中不能改） |
| Speak to Meeting 菜单 | 翻译并说出你的话：选对方听到的语言、语音、输出设备（默认 BlackHole），可选同时送出原声；"播放开场说明"告诉对方你在用实时翻译并告知录音；可选不保存通话录音；可选把对方的话翻译后念给你听 |

**阅读**

| 操作 | 说明 |
|---|---|
| 魔棒（Clean） | 切换原文 / 精简版 |
| 翻译按钮 | 点按显示或隐藏翻译；小箭头菜单里选翻译成中文、英语或日语，"朗读翻译"把别人说的话翻译后在耳机里念出来 |
| 字幕按钮（任何程序里 ⌃⌥S） | 悬浮字幕；按住字幕拖动，鼠标移上去可以调宽度、字号、只看译文（第一次打开时字幕上方会提示，鼠标移上去过一次就不再显示）；外观在 设置 → 字幕 里调 |
| ⭐ 只看重点 | 只显示标为重点的段落 |
| 段落时间戳 ▶ | 从这里播放原声；底部播放条可暂停、快退快进 5 秒、拖动、调 1×–2× 速度 |
| 点说话人名字 | 改名（打开日历命名后可以直接选受邀的人）；右键可以合并到另一个说话人 |
| 右键段落 | 朗读原文或译文（稍慢，适合跟读）、标记重点、编辑文字（翻译会重新生成；空一行就拆成两段）、与上一段合并、改说话人或新建说话人、复制、删除；改错了按 ⌘Z 撤销 |

**整理**

| 操作 | 说明 |
|---|---|
| ✨ 摘要 | 生成概述、要点、待办事项和生词，用翻译语言写，显示在转写最上面；小箭头菜单里选对话类型（通用、会议、课堂或讲座、面试或访谈） |
| 笔记 | 右侧面板记自己的笔记（录音前也可以先写议程） |
| 提问 | 右侧面板就当前转写提问，回答保存在转写里；"我错过了什么？"总结最近 5 分钟 |
| 导入按钮 / ⌘O / 拖文件进窗口 | 转写音频或视频文件（可多选，排队依次转写）；状态栏显示进度，可以取消 |
| ⇧⌘O / 拖网页链接进窗口 | 从 YouTube 等链接下载音频并转写；右键转写可以打开原视频 |
| 导出菜单 | 复制文字（⇧⌘C）、Markdown 笔记、Word 文档、PDF、SRT / WebVTT 字幕、纯文本、带字幕的视频（转写的是视频文件时，字幕画进画面另存一份 .mp4，用时约为视频长度的六分之一）、录音（你和对方混成一个 .m4a）、分享。字幕时间从开始录音算起 |
| 左侧列表和搜索框 | 历史转写，按今天、昨天、过去 7 天……分组；右键加星标（排在最上面）、重命名、在访达中显示、删除；新建；搜索原文、译文、笔记、摘要、说话人，状态栏显示"第几个，共几个"，⌘G / ⇧⌘G 跳到下一个 / 上一个 |

**其他**

| 操作 | 说明 |
|---|---|
| 设置（⌘,） | 通用（界面语言、翻译、自动摘要、快捷键、登录时打开、菜单栏时长、浮动录音条、程序坞图标、会议提醒、日历命名）、音频（麦克风、电脑声音、按声音认人和认识的人、自动停止）、说给会议听、字幕（含保留前几句）、AI（API key、Claude Code 或 Codex 订阅）、自定义词汇、模型与存储（模型、录音保留时间、全部导出为 Markdown、笔记文件夹） |
| 菜单栏 Earshot 图标 | 开始/停止、暂停、语言、翻译、字幕、界面语言、设置；录音时图标变成实心并显示时长 |
| 窗口 → 问所有转写（⌥⌘A） | 就所有转写提问；提问面板里也有入口；回答下面的来源点一下打开那份转写 |
| 窗口 → 生词本（⌥⌘V） | 所有转写的生词、意思和原句；点转写名打开那份转写；导出为单词卡（CSV） |
| 帮助菜单 | 欢迎页、设置向导、本版新功能、检查更新、键盘快捷键一览、导出诊断信息（版本、设置、设备、日志，不含转写内容）、第三方许可声明 |

不戴耳机也可以：外放时麦克风会把扬声器的声音再录一遍，"去除扬声器回声"（默认打开）会认出这些重复。**做跟读练习时要关掉它**，否则你跟读的句子会被当成回声删掉。

戴 AirPods 也没问题：电脑声音在送到耳机之前就被抓取，录音中途戴上或摘下耳机会自动重连。麦克风默认用 Mac 自带的，因为蓝牙耳机的麦克风一启用，耳机就会切到通话模式，声音变闷；系统默认输入是 BlackHole 这类虚拟设备时也一样。

转写保存在 `~/Library/Application Support/Earshot/Transcripts/`（JSON），录音在同一目录的 `Audio/<转写 ID>/` 下（每路每小时约 14 MB；可以关闭保存录音，或在设置里设定保留时间）。打不开的转写文件不会被删，状态栏会提示并能直接打开所在文件夹。

### 说给会议听支持的程序

前提：说给会议听已打开、正在录音（"对方听到"默认是英语）。最省事的是打开说给会议听菜单里的"设为系统麦克风"：麦克风跟随系统默认的程序就都不用另外设置。

| 程序 | 怎么用 | 实测 |
|---|---|---|
| FaceTime（视频、语音、链接通话） | 跟随系统，或菜单"视频 → 麦克风"选 BlackHole 2ch | ✅ |
| iPhone 电话转到 Mac 上接 | 走 FaceTime 程序，同上（iPhone：设置 → 电话 → 在其他设备上通话；Mac：FaceTime 设置 → 来自 iPhone 的通话） | 未测 |
| 微信 | 没有麦克风设置，靠"设为系统麦克风"；先在 Earshot 点开始，再拨或接通话 | ✅ |
| WhatsApp 桌面版 | 一般跟随系统 | 未测 |
| Zoom、腾讯会议、飞书、钉钉、Teams、Google Meet、Webex、Slack、Discord、Telegram | 麦克风默认一般是"与系统相同"，不用改；指定了某个麦克风的话，改成"与系统相同"或选 BlackHole 2ch | 未测 |

用不了的情况：在 iPhone 上直接接的电话或通话（Mac 拿不到声音）；程序里锁定了某个真实麦克风（改成"与系统相同"或 BlackHole）。

## 测试

```sh
./scripts/test.sh                # 单元测试，几秒钟
./scripts/test.sh --integration  # 加上真实模型的集成测试，约 3 分钟（BlackHole 套件单独最后跑）
```

界面截图（不需要屏幕，比如在没人看的机器上检查布局）：`EARSHOT_SNAPSHOTS=<文件夹> ./scripts/test.sh --filter SnapshotRender`，主窗口、设置、生词本、说话统计等会存成 PNG。

集成测试用 `Tests/EarshotTests/Fixtures/` 里系统 `say` 合成的对话（英语、日语、中文、韩语和三种语言混合，都是两个人；粤语一个人，另有一段视频）跑真实模型，检查关键句子识别出来、两个人分对、每句的语言判断正确。还有一个 3 小时、3000 段转写的性能测试。`./scripts/test.sh --benchmark`（约 11 分钟）为每种语言合成 24 句会议用语，干净、加噪声、电话音质各一遍，分别交给苹果单独识别和 Earshot，比较错误率，结果见设计文档"准确度实测"。

## 项目结构

以下路径都在 `mac/` 下。

```
Sources/Earshot/
  AppLauncher.swift                        启动时决定是 Earshot 还是简易版
  EarshotApp.swift, ContentView.swift      主窗口
  SubtitlesApp.swift, SubtitlesView.swift  简易版（Hibiki 同声字幕）
  SubtitleFiles.swift                      在视频旁边写字幕文件
  SubtitledVideo.swift                     把字幕画进视频画面，另存一份
  TranscriptStore.swift                    界面状态和设置（所有可变状态都在这里）
  TranscriptStore+Recording.swift          开始/停止、暂停、定稿文字、去回声、静音自动停止、转写库
  TranscriptStore+Translation.swift        翻译段落和灰字、AI 润色
  TranscriptStore+AI.swift                 摘要、章节、提问、口语教练
  TranscriptStore+Voices.swift             我的声音、按声音认人
  TranscriptStore+Editing.swift            编辑和撤销
  TranscriptStore+Import.swift             导入文件和链接
  TranscriptStore+Meetings.swift           会议提醒、日历命名
  TranscriptStore+SpokenTranslation.swift  说给会议听
  TranscriptStore+ReadingAloud.swift       把对方的话翻译后念给你听
  TranscriptStore+Updates.swift            检查新版本
  Transcript.swift, SessionLibrary.swift   数据模型、保存与读取
  TranscriptionLanguage.swift              支持的语言及各自的模型
  MicrophoneCapture.swift, SystemAudioCapture.swift, AudioDevices.swift   采集声音、设备
  CaptureTimeline.swift                    采集中断时补静音，让时间对得上
  SourcePipeline.swift                     每路声音的处理流程（含 ModelLibrary：模型只加载一次）
  ModelPreparer.swift                      开始录音前同时加载苹果语音模型、识别模型和说话人模型
  LiveTranscriber.swift                    苹果 SpeechAnalyzer，实时预览
  SpeakerTracker.swift                     Sortformer 区分说话人
  SpeechRecognizers.swift                  定稿识别：Parakeet、SenseVoice、自动识别语言
  SentenceAligner.swift                    切句和对齐（纯函数）
  TextCleaner.swift, EchoFilter.swift      精简模式、去回声（含 RecentSpeech：自己刚念过的话）
  SpeakerStats.swift                       说话统计
  WordReplacements.swift                   自定义词汇
  BlackHoleInstaller.swift                 一键安装 BlackHole（下载官方安装包、校验、输一次密码直接装好）
  ModelSource.swift                        模型下载来源（Hugging Face 或国内镜像），失败时换另一个
  ModelCatalog.swift                       所有模型的清单：用途、大小、来源、许可；界面里的大小从这里取，测试核对许可声明和 README
  Translator.swift                         翻译（苹果 Translation 框架）
  ClaudePolish.swift, AIBackends.swift    可选 AI：润色翻译、摘要、问答；API key 或 Claude Code / Codex 订阅
  SubtitlePanel.swift                      悬浮字幕
  StatusLine.swift                         主窗口状态栏显示哪条消息（优先顺序）
  LanguageMismatch.swift                   选定的语言和听到的对不上时（连续几句都是另一种语言）提醒
  SystemAudioCheck.swift                   电脑在出声却收不到时，判断是不是"系统音频录制"权限没开
  RecordingBar.swift                       浮动录音条（录音时长不算暂停）
  SpeechOutput.swift, ReadAloud.swift      说给会议听、朗读段落
  SpeechQueue.swift                        要说的句子按顺序说出（并行准备、可整体取消、卡住的跳过）
  SpeechPolisher.swift                     说给会议听时润色你本来就说的语言（本机模型；预览功能，默认隐藏）
  SystemInputSwitcher.swift                说给会议听期间把系统麦克风换成虚拟设备（微信等）
  SpeechSynthesis.swift                    Kokoro 自然语音、整句合成、攒整句再说
  Summarizer.swift, TranscriptQA.swift, ChatView.swift   摘要、问 AI（苹果本机大模型）
  Chapters.swift, SpeakerTimeline.swift    章节、说话人时间轴
  NotesView.swift                          笔记
  SpeakingCoach.swift, CoachView.swift     口语教练（预览功能，默认隐藏）
  VocabularyNotebook.swift                 生词本
  LibraryQA.swift, LibraryChatView.swift   问所有转写
  FileTranscriber.swift, LinkDownloader.swift   导入文件、从链接下载
  AudioRecorder.swift, PlaybackController.swift   保存录音、回放
  RecordingExporter.swift                  把录音混成一个文件导出
  TranscriptExporter.swift, TranscriptSearch.swift   导出、搜索
  NotesFolderSync.swift                    同步到笔记文件夹
  VoiceProfile.swift, VoiceSetupView.swift 认出"我"
  VoiceLibrary.swift                       按声音认人（声纹库）
  MeetingDetector.swift, CalendarEvents.swift   会议提醒、日历命名
  MenuBarMenu.swift, GlobalHotKey.swift, AppPresence.swift   菜单栏、快捷键、登录和程序坞
  URLCommands.swift, ShortcutsView.swift   earshot:// 链接、快捷键一览
  ThirdPartyNotices.swift                  第三方许可声明（Resources/ThirdPartyNotices.txt）
  SidebarGroups.swift                      转写列表分组
  SettingsView.swift, Storage.swift, WelcomeView.swift   设置、存储、欢迎页
  UpdateChecker.swift                      每天看一次有没有新版本（读公开发布仓库的 latest.json）
  WhatsNew.swift                           更新后显示一次本版新功能
  SetupAssistant.swift                     首次设置向导（语言、权限、翻译语言包、模型、Apple 智能）
  Diagnostics.swift, PCMConverter.swift    日志和诊断、音频格式转换
Resources/                                 Info.plist、图标、中文界面（zh-Hans.lproj）
Tests/EarshotTests/                        Swift Testing 测试和测试音频
scripts/                                   build.sh、make-dmg.sh、publish-release.sh、test.sh、setup-signing.sh、make-icon.swift
docs/                                      设计文档、开发记录、backlog
```

## 文档

- [更新日志](CHANGELOG.md)：每个版本新增了什么
- [设计文档](docs/DESIGN.md)：整体架构、每个技术选择的理由、已知限制
- [开发记录：走过的弯路](docs/LESSONS.md)：试过但放弃的方案，以及踩过的坑
- [安装说明](docs/INSTALL.md)：从 DMG 安装、第一次打开、权限、模型下载、卸载（DMG 里也有一份）
- [Backlog](docs/BACKLOG.md)：还没做的事（跨平台和 iPhone 版、热词增强）
- [CLAUDE.md](CLAUDE.md)：项目规则（每个功能都要有测试、一个功能一个提交、提交后推送）

## 致谢

完整的许可声明见 [Resources/ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt)。

- [FluidAudio](https://github.com/FluidInference/FluidAudio)（Apache 2.0）：Parakeet、SenseVoice、Sortformer 的 Core ML 版本和 Swift 接口
- NVIDIA [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) 和 [Sortformer](https://huggingface.co/nvidia/diar_streaming_sortformer_4spk-v2)，阿里 FunAudioLLM [SenseVoice](https://huggingface.co/FunAudioLLM/SenseVoiceSmall)
- Apple SpeechAnalyzer、Translation、Foundation Models
