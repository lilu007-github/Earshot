import AppKit
import FluidAudio
import Foundation
import Observation

@MainActor
@Observable
final class TranscriptStore {
    enum Status: Equatable {
        case idle
        case preparing(String)
        case running
        case failed(String)
    }

    static let saveDelay: Duration = .seconds(1)

    let library: SessionLibrary
    var status: Status = .idle {
        didSet { if status != oldValue { applyRecordingBarVisibility() } }
    }
    var session = TranscriptSession() {
        didSet {
            // A note about the last recording stopping by itself belongs to that transcript only.
            if oldValue.id != session.id { stoppedForSilence = false }
        }
    }
    var previews: [AudioSource: String] = [:] {
        didSet { translatePreviews() }
    }

    /// Improve finished paragraphs' translations with Claude (sends text to Anthropic; off by default).
    var polishWithClaude: Bool {
        didSet {
            defaults.set(polishWithClaude, forKey: "polishWithClaude")
            polishPending()
        }
    }
    /// Write summaries and answer questions with Claude instead of the on-device model.
    var useClaudeForAI: Bool {
        didSet { defaults.set(useClaudeForAI, forKey: "useClaudeForAI") }
    }
    /// Where the AI features get their answers: an API key or a subscription's command-line tool.
    var aiBackend: AIBackend {
        didSet { defaults.set(aiBackend.rawValue, forKey: "aiBackend") }
    }
    /// The installed command-line tool for `backend`, if any; replaced in tests.
    @ObservationIgnored var findTool: (AIBackend) -> URL? = { backend in
        switch backend {
        case .apiKey: nil
        case .claudeCode: CommandLineCompleter.find("claude")
        case .codex: CommandLineCompleter.find("codex")
        }
    }
    /// What answers AI requests with the chosen backend; nil when it isn't set up (no key, tool missing).
    var aiClient: (any TextCompleting)? {
        switch aiBackend {
        case .apiKey:
            guard let key = claudeAPIKey, !key.isEmpty else { return nil }
            return ClaudeClient(apiKey: key, model: claudeModel, session: claudeSession)
        case .claudeCode:
            return findTool(.claudeCode).map {
                CommandLineCompleter(tool: .claudeCode(model: claudeModel.claudeCodeAlias), executable: $0)
            }
        case .codex:
            return findTool(.codex).map { CommandLineCompleter(tool: .codex(model: usableCodexModel, effort: nil), executable: $0) }
        }
    }
    /// The AI backend for everything but polishing (summaries, chapter titles, questions, Ask All Transcripts, the
    /// speaking coach): only with "Summaries and Questions" on. The coach and Ask All Transcripts used to take
    /// `aiClient` directly, so a key entered only for polishing sent excerpts of every transcript off-device
    /// without that opt-in.
    var aiClientForAnswers: (any TextCompleting)? { useClaudeForAI ? aiClient : nil }
    /// Where questions, summaries, and coaching are processed right now.
    var aiPlace: AIPlace { aiClientForAnswers == nil ? .onDevice : .cloud(aiBackend) }
    var activeSummarizer: any Summarizing {
        guard let client = aiClientForAnswers else { return summarizer }
        return ClaudeSummarizer(client: client)
    }
    /// Whether Apple's on-device model is available; replaced in tests.
    @ObservationIgnored var appleIntelligence: () -> AppleIntelligenceUnavailable? = { AppleIntelligenceUnavailable.current }
    /// Why summaries can't be written right now: they need Apple's on-device model (no Claude or ChatGPT set up)
    /// and it is unavailable. nil when they can.
    var summaryUnavailable: AppleIntelligenceUnavailable? {
        guard activeSummarizer is OnDeviceSummarizer else { return nil }
        return appleIntelligence()
    }
    /// Replaced in tests.
    @ObservationIgnored var chapterTitler: (any ChapterTitling)?
    var activeChapterTitler: any ChapterTitling {
        if let chapterTitler { return chapterTitler }
        guard let client = aiClientForAnswers else { return OnDeviceChapterTitler() }
        return ClaudeChapterTitler(client: client)
    }
    var activeCoach: any SpeakingCoaching {
        speakingCoach ?? (aiClientForAnswers.map { AISpeakingCoach(client: $0) } ?? OnDeviceSpeakingCoach())
    }
    var activeLibraryAnswerer: any LibraryAnswering {
        libraryAnswerer ?? (aiClientForAnswers.map { AILibraryAnswerer(client: $0) } ?? OnDeviceLibraryAnswerer())
    }
    // MARK: - Speaking coach


    /// Replaced in tests.
    @ObservationIgnored var speakingCoach: (any SpeakingCoaching)?
    var isCoaching = false
    var coachingError: String?

    /// The speaker to coach by default: the user's own voice if recognized, else whoever spoke most into
    /// the microphone, else whoever spoke most.
    var defaultCoachedSpeaker: SpeakerKey? {
        if let me = session.speakers.first(where: { $0.value.isMe == true })?.key { return me }
        let counts = Dictionary(session.entries.map { ($0.speaker, $0.text.count) }, uniquingKeysWith: +)
        return counts.filter { $0.key.source == .microphone }.max { $0.value < $1.value }?.key
            ?? counts.max { $0.value < $1.value }?.key
    }

    var activeAnswerer: any TranscriptAnswering {
        guard let client = aiClientForAnswers else { return answerer }
        return ClaudeAnswerer(client: client)
    }
    /// How Claude is reached; tests answer from a stub.
    @ObservationIgnored var claudeSession: URLSession = .shared
    var claudeModel: ClaudeClient.Model {
        didSet { defaults.set(claudeModel.rawValue, forKey: "claudeModel") }
    }
    /// The Codex model for AI features; empty uses the user's own Codex settings.
    var codexModel: String {
        didSet { defaults.set(codexModel, forKey: "codexModel") }
    }
    /// The models the user's Codex lists; replaced in tests.
    @ObservationIgnored var codexModelList: () -> [String] = { CodexModels.available() }
    /// Whether a chosen Codex model can be asked for: set, and in Codex's list (which Codex keeps to what the
    /// account can use; a user picked gpt-6.1-sol from an older list and every request was refused). An empty or
    /// unreadable list proves nothing, so the choice stands.
    func isCodexModelUsable(_ model: String) -> Bool {
        guard !model.isEmpty else { return false }
        let listed = codexModelList()
        return listed.isEmpty || listed.contains(model)
    }
    /// The Codex model for AI features: the one chosen if usable, otherwise Codex's own setting (nil).
    var usableCodexModel: String? { isCodexModelUsable(codexModel) ? codexModel : nil }
    /// The Anthropic API key (kept in the keychain by Settings); nil when none is set.
    var claudeAPIKey: String?
    /// Makes the polisher; replaced in tests.
    @ObservationIgnored var makePolisher: () -> (any TranslationPolishing)? = { nil }
    @ObservationIgnored var polishing: Set<TranscriptEntry.ID> = []
    /// After a failed request, polishing pauses for a minute instead of failing on every new paragraph.
    @ObservationIgnored var polishPausedUntil = Date.distantPast
    /// After a translation fails, nothing is retried before this: every new sentence used to fire a failing
    /// request for every untranslated paragraph (hundreds in a long session with a language pack missing).
    @ObservationIgnored var translationPausedUntil = Date.distantPast
    static let translationRetryPause: TimeInterval = 30

    /// A folder that gets a Markdown copy of every transcript, kept up to date; nil when off.
    var notesFolder: String? {
        didSet {
            defaults.set(notesFolder, forKey: "notesFolder")
            if notesFolder != nil, notesFolder != oldValue { syncAllNotes() }
        }
    }
    var notesSyncError: String?

    /// Learn the voices of people you name, and name them in new transcripts.
    var recognizeVoices: Bool {
        didSet { defaults.set(recognizeVoices, forKey: "recognizeVoices") }
    }
    let voiceLibrary: VoiceLibrary
    let embedder: any VoiceEmbedding
    let speakerAudio: any SpeakerAudioReading

    /// Stop recording after this many minutes without speech; 0 means never.
    var autoStopMinutes: Int {
        didSet { defaults.set(autoStopMinutes, forKey: "autoStopMinutes") }
    }
    /// When something was last heard while recording.
    var lastActivity = Date.now
    /// True when the last recording stopped by itself because nobody spoke.
    var stoppedForSilence = false
    @ObservationIgnored var silenceWatch: Task<Void, Never>?

    /// How loud each source is right now, 0–1, while recording.
    var levels: [AudioSource: Float] = [:]
    @ObservationIgnored var levelWatch: Task<Void, Never>?

    /// Whole seconds recorded so far, not counting pauses, for the menu bar; changes once a second while recording.
    var elapsedSeconds = 0

    /// Recorded time not counting pauses, for the floating bar and the menu bar.
    var recordingClock = RecordingClock(startedAt: .now)

    /// The floating recording bar while recording (Settings → General).
    var showRecordingBar: Bool {
        didSet {
            defaults.set(showRecordingBar, forKey: "showRecordingBar")
            applyRecordingBarVisibility()
        }
    }
    /// Shows the bar; nil in Hibiki and in tests that don't check it.
    @ObservationIgnored var recordingBar: (any RecordingBarPresenting)?
    /// Loads the models a recording needs; replaced in tests.
    @ObservationIgnored var modelPreparer = ModelPreparer.live
    /// How long loading may take before the status line explains why it is slow; shortened in tests.
    @ObservationIgnored var slowLoadingAfter: Duration = .seconds(10)
    /// Set by `startPrewarming` in the apps (never in tests): models are then loaded ahead of Start.
    @ObservationIgnored var prewarms = false
    @ObservationIgnored var prewarmTask: Task<Void, Never>?
    /// Whether the models a recording in this language (nil: Automatic) needs are on disk; replaced in tests.
    @ObservationIgnored var modelsOnDisk: (TranscriptionLanguage?) -> Bool = {
        Storage.hasModel(for: $0 ?? .chinese) && Storage.hasSpeakerModel()
    }


    /// What summaries emphasize.
    var summaryStyle: SummaryStyle {
        didSet { defaults.set(summaryStyle.rawValue, forKey: "summaryStyle") }
    }

    /// Write a summary when recording stops or a file finishes importing.
    var summarizeWhenDone: Bool {
        didSet { defaults.set(summarizeWhenDone, forKey: "summarizeWhenDone") }
    }

    /// Name new transcripts after the calendar meeting going on when recording starts.
    var nameFromCalendar: Bool {
        didSet { defaults.set(nameFromCalendar, forKey: "nameFromCalendar") }
    }

    /// Corrections applied to each finished sentence (Settings → Custom Words).
    var wordReplacements: [WordReplacement] {
        didSet { WordReplacements.save(wordReplacements, to: defaults) }
    }

    /// Drop microphone text that is only the speakers being picked up (see `EchoFilter`). Off for
    /// shadowing practice, when you deliberately repeat what a video says.
    var removeSpeakerEcho: Bool {
        didSet { defaults.set(removeSpeakerEcho, forKey: "removeSpeakerEcho") }
    }
    /// Whether system audio is being transcribed right now; echo can only be detected against it.
    var systemAudioActive = false
    /// The name of an app that has been playing sound for a while, yet system audio capture delivered only
    /// silence: the "System Audio Recording" permission is the likely cause (`SilentCaptureDetector`). The
    /// status bar says so; nil when all is well.
    var systemAudioBlocked: String?
    @ObservationIgnored var silentCapture = SilentCaptureDetector()
    /// The apps playing sound right now; tests answer with a fixed set.
    @ObservationIgnored var playingApps: @Sendable () -> Set<String> = { AudioProcesses.playingApps() }
    /// How long microphone text waits for system audio's copy of the same words, which may commit later.
    var echoHoldSeconds: TimeInterval = 2.5
    var heldMicrophonePieces: [(piece: SourcePipeline.Piece, time: Date)] = []
    var echoFlush: Task<Void, Never>?
    /// When each recent piece began, for timing the other side sending the user's words back.
    @ObservationIgnored var sentenceStarts = SentenceStarts()

    var isFilteringEcho: Bool { removeSpeakerEcho && systemAudioActive }

    /// Live previews, minus microphone text that is just the speakers' sound.
    var visiblePreviews: [AudioSource: String] {
        guard let microphone = previews[.microphone], !microphone.isEmpty else { return previews }
        if isSpokenEcho(microphone) {
            var visible = previews
            visible[.microphone] = nil
            return visible
        }
        guard isFilteringEcho else { return previews }
        let system = recentSystemText(around: .now) + " " + (previews[.system] ?? "")
        guard EchoFilter.isEcho(microphone, of: system) else { return previews }
        var visible = previews
        visible[.microphone] = nil
        return visible
    }
    /// Rough Chinese for the grey live text, replaced by the paragraph's translation once it is committed.
    var previewTranslations: [AudioSource: String] = [:]
    var previewsTranslating: Set<AudioSource> = []
    /// The rough translation of live text that was just committed, kept until its paragraph's own translation
    /// arrives (or `heldTranslationLimit` passes), so the newest sentence of the subtitles is never without one.
    var heldTranslations: [AudioSource: HeldTranslation] = [:]
    /// Which sources to transcribe. Changed mid-recording, the source starts or stops at once
    /// (`applySourceChoice`); the last one on can't be turned off while recording.
    var captureMicrophone = true {
        didSet { sourceChoiceChanged(.microphone, from: oldValue) }
    }
    /// The microphone the user picked, by device UID; nil picks automatically (see `AudioInputDevices.choose`).
    var microphoneUID: String? {
        didSet {
            defaults.set(microphoneUID, forKey: "microphoneUID")
            // Mid-recording, move capture to the new microphone without stopping.
            if oldValue != microphoneUID, status == .running { microphone?.switchDevice() }
        }
    }
    var captureSystemAudio = true {
        didSet { sourceChoiceChanged(.system, from: oldValue) }
    }
    /// Capture system audio from one app only (bundle ID); nil takes every app.
    var systemAudioApp: String? {
        didSet { defaults.set(systemAudioApp, forKey: "systemAudioApp") }
    }
    /// The language picked in the menu; nil detects it automatically, sentence by sentence.
    var languageChoice: TranscriptionLanguage? {
        didSet {
            defaults.set(languageChoice?.rawValue ?? "automatic", forKey: "language")
            mismatchDetectors.removeAll()
            mismatchBySource.removeAll()
            if languageChoice != oldValue { prewarmModels() }
            // A fixed language decides at once, either way; Automatic waits for the next sentence.
            if speaker != nil, let languageChoice {
                passingOwnVoice = !polishSpeech && languageChoice == spokenLanguage
            }
        }
    }
    /// The languages Automatic chooses among, in order of preference: a sentence guessed as another language is
    /// read again as one of these. Defaults to the system language and English.
    var automaticLanguages: [TranscriptionLanguage] {
        didSet {
            if automaticLanguages.isEmpty { automaticLanguages = oldValue }   // at least one
            defaults.set(automaticLanguages.map(\.rawValue), forKey: "automaticLanguages")
        }
    }
    /// What automatic detection last heard; the next automatic recording's preview starts in it.
    var detectedLanguage: TranscriptionLanguage? {
        didSet { defaults.set(detectedLanguage?.rawValue, forKey: "detectedLanguage") }
    }
    /// The language being spoken now, as far as Earshot knows.
    var language: TranscriptionLanguage { languageChoice ?? detectedLanguage ?? .english }
    /// With a fixed language, the language a source keeps hearing instead (`LanguageMismatch`, one per source:
    /// the user speaking Chinese into the microphone mustn't hide an English video on system audio); the
    /// status bar suggests changing the setting. Empty while all agrees or with Automatic.
    var mismatchBySource: [AudioSource: TranscriptionLanguage] = [:]
    var languageMismatch: TranscriptionLanguage? { mismatchBySource[.system] ?? mismatchBySource[.microphone] }
    @ObservationIgnored var mismatchDetectors: [AudioSource: LanguageMismatch] = [:]

    var pipelines: [AudioSource: SourcePipeline] = [:]
    /// Each running source's clock: how much audio it has passed on, so a source started mid-recording knows
    /// where on the recording's audio time it begins.
    @ObservationIgnored var timelines: [AudioSource: CaptureTimeline] = [:]
    /// Seconds after `pipelineStart` at which a source started mid-recording began; its pipeline counts from 0.
    @ObservationIgnored var sourceOffsets: [AudioSource: TimeInterval] = [:]
    /// Sources turned on or off mid-recording, one change at a time.
    @ObservationIgnored var sourceChange: Task<Void, Never>?

    /// The user's voice, used to label their microphone speech in every recording.
    var voiceProfile: VoiceProfile?
    let voiceStore: VoiceProfileStore
    /// The microphone diarizer's slot for the user's voice in the current run.
    var microphoneMeSlot: Int?
    /// Keep each recording's audio so transcripts can be played back.
    var saveAudio: Bool {
        didSet { defaults.set(saveAudio, forKey: "saveAudio") }
    }
    /// Save audio when Speak to Meeting is on (calls), too. Off keeps only the text of calls, for places where
    /// recording a call needs everyone's consent.
    var saveAudioWhenSpeaking: Bool {
        didSet { defaults.set(saveAudioWhenSpeaking, forKey: "saveAudioWhenSpeaking") }
    }
    /// Whether this run's audio files are actually being written, which the introduction tells the other side;
    /// `savesAudioThisRun` is only whether to try (a recorder that fails to start leaves this false).
    var isSavingAudio = false
    /// Where models download from (Hugging Face, or its mirror for mainland China).
    var modelSource: ModelSource {
        didSet {
            defaults.set(modelSource.rawValue, forKey: ModelSource.key)
            ModelSource.apply(modelSource)
        }
    }
    /// Days to keep recordings; 0 keeps them forever.
    var keepRecordingsDays: Int {
        didSet {
            defaults.set(keepRecordingsDays, forKey: "keepRecordingsDays")
            deleteOldRecordings()
        }
    }

    /// Shows the voice setup sheet in the main window (it can be requested from the menu bar).
    var showVoiceSetup = false
    /// Offer to start transcribing when a meeting app starts using the microphone.
    var detectMeetings: Bool {
        didSet {
            defaults.set(detectMeetings, forKey: "detectMeetings")
            if detectMeetings { watchForMeetings() } else { meetingWatch?.cancel(); meetingWatch = nil }
        }
    }
    var meetingDetector = MeetingDetector()
    /// Let earshot:// links start, stop and pause recording, and add notes. Off by default: any web page can open
    /// such a link, and once the browser was told to always allow it, nothing asks again (`URLCommand`).
    var allowLinkControl: Bool {
        didSet {
            defaults.set(allowLinkControl, forKey: "allowLinkControl")
            if allowLinkControl { blockedLinkCommand = false }
        }
    }
    /// A link tried to control recording while `allowLinkControl` was off; the status bar says how to allow it.
    var blockedLinkCommand = false
    var meetingWatch: Task<Void, Never>?

    /// Shows the welcome sheet: on first launch, or from the Help menu.
    var showWelcome = Welcome.shouldShow()
    /// A newer version from the release feed, offered in the status bar.
    var availableUpdate: UpdateInfo?
    /// The answer to Help → Check for Updates when there is nothing new (or the check failed).
    var updateCheckMessage: String?
    /// How long "is the latest version" stays in the status bar.
    @ObservationIgnored var updateMessageLifetime: Duration = .seconds(8)
    /// The version to compare the feed with; tests set one (the test runner's bundle has none).
    @ObservationIgnored var appVersion: String? = WhatsNew.currentVersion
    /// Reads the release feed; tests answer from data.
    @ObservationIgnored var updateFeed: @Sendable (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 }
    /// Look for a new version once a day.
    var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") }
    }
    /// This version's notes, once after an update.
    var showWhatsNew = WhatsNew.shouldShow(version: WhatsNew.currentVersion, isFirstLaunch: Welcome.shouldShow())
    /// The first-run setup assistant; shown after the welcome sheet the first time (and again at launch if the
    /// user quit before finishing it), or from the Help menu.
    var showSetup = SetupAssistant.shouldResume()
    /// Asks for a video link to transcribe (File → Transcribe from Link).
    var showLinkPrompt = false
    // MARK: Spoken translation settings


    /// Speak the user's own words, translated, into a meeting app's microphone (see `SpeechOutput`).
    var speakTranslation: Bool {
        didSet {
            defaults.set(speakTranslation, forKey: "speakTranslation")
            // Turned on or off mid-recording (a call that turns out to need it): start or stop right away.
            guard oldValue != speakTranslation, status == .running else { return }
            if speakTranslation { startSpeechOutput() } else { stopSpeechOutput() }
        }
    }
    /// The language the other side hears.
    var spokenLanguage: TranscriptionLanguage {
        didSet {
            defaults.set(spokenLanguage.rawValue, forKey: "spokenLanguage")
            passingOwnVoice = speaker != nil && speaksSpokenLanguageOnly
            if !useSystemVoice, KokoroSynthesizer.supports(spokenLanguage) {
                speaker?.prepareNaturalVoice(for: spokenLanguage)
            }
        }
    }
    /// Output device by UID; nil picks a virtual device such as BlackHole.
    var speechOutputUID: String? {
        didSet {
            defaults.set(speechOutputUID, forKey: "speechOutputUID")
            // The device is fixed when the output starts: changing it mid-recording starts the output again.
            guard oldValue != speechOutputUID, speaker != nil else { return }
            stopSpeechOutput()
            startSpeechOutput()
        }
    }
    /// The best installed system voice instead of the natural voice (`naturalVoice`).
    var useSystemVoice: Bool {
        didSet {
            defaults.set(useSystemVoice, forKey: "useSystemVoice")
            speaker?.useSystemVoice = useSystemVoice
            if !useSystemVoice, KokoroSynthesizer.supports(spokenLanguage) { speaker?.prepareNaturalVoice(for: spokenLanguage) }
        }
    }
    /// A woman's or a man's natural voice, so the other side hears a voice like the speaker's.
    var naturalVoice: NaturalVoice {
        didSet {
            defaults.set(naturalVoice.rawValue, forKey: "naturalVoice")
            guard oldValue != naturalVoice, let speaker else { return }
            speaker.naturalVoice = naturalVoice
            if KokoroSynthesizer.supports(spokenLanguage) { speaker.prepareNaturalVoice(for: spokenLanguage) }
        }
    }
    /// When the user already speaks `spokenLanguage`, say it corrected and more natural (`speechPolisher`) instead
    /// of not at all. A preview feature (`previewFeatures`): without the flag the toggle isn't shown and a saved
    /// choice is ignored, until polishing has been tried on real calls.
    var polishSpeech: Bool {
        didSet {
            defaults.set(polishSpeech, forKey: "polishSpeech")
            if polishSpeech { passingOwnVoice = false }
        }
    }
    /// Also send the user's own voice, so words already in `spokenLanguage` get through too.
    var sendOriginalVoice: Bool {
        didSet {
            defaults.set(sendOriginalVoice, forKey: "sendOriginalVoice")
            applyOriginalVoiceLevel()
        }
    }
    static let originalVoiceVolume: Float = 0.35
    /// The user's own voice at full volume, while they speak the language the other side hears (`passingOwnVoice`).
    static let ownVoiceVolume: Float = 1
    /// Read what the other side says (system audio), translated into `translationTarget`, aloud to the user, for
    /// calls where they aren't looking at the screen. Off by default: reading the subtitles is about 3 s faster.
    var readOtherSideAloud: Bool {
        didSet {
            defaults.set(readOtherSideAloud, forKey: "readOtherSideAloud")
            guard status == .running else { return }
            if readOtherSideAloud { startReadingAloud() } else { stopReadingAloud() }
        }
    }
    /// While speaking into a meeting, make the meeting device the system microphone, for apps such as WeChat
    /// that have no microphone setting of their own.
    var switchSystemMicrophone: Bool {
        didSet {
            defaults.set(switchSystemMicrophone, forKey: "switchSystemMicrophone")
            guard speaker != nil else { return }
            if switchSystemMicrophone { engageSystemMicrophone() } else { systemInput.release() }
        }
    }
    let systemInput: SystemInputSwitcher
    @ObservationIgnored var terminationObserver: NSObjectProtocol?
    var speechError: String?
    /// Why a source stopped delivering audio mid-recording, for the status bar; cleared on the next start.
    var captureError: String?
    /// Installing BlackHole from the Speak to Meeting menu. Kept here rather than in the menu item's view, which is
    /// thrown away when the menu closes: "Downloading…" and a failed download or checksum were never seen from the
    /// menu bar, and a second click downloaded again and opened a second Installer.
    enum BlackHoleInstallProgress: Equatable { case idle, downloading, installed, needsRestart, opened, failed(String) }
    var blackHoleInstall: BlackHoleInstallProgress = .idle
    var blackHoleInstallError: String? {
        if case .failed(let message) = blackHoleInstall { message } else { nil }
    }
    /// Replaced in tests.
    @ObservationIgnored var blackHoleInstaller: @MainActor () async throws -> BlackHoleInstaller.Outcome = {
        try await BlackHoleInstaller.install()
    }
    /// Plays the spoken translation into the meeting device while recording (a `SpeechOutput`); set in tests to
    /// observe what would be said.
    var speaker: (any Speaking)?
    /// The user's words waiting to be spoken as one utterance, and the task that watches for its end.
    @ObservationIgnored var utterance = UtteranceCollector()
    @ObservationIgnored var utteranceWatch: Task<Void, Never>?
    /// The pending utterance, already being translated while Earshot waits to be sure the user has finished.
    @ObservationIgnored var earlyTranslation: EarlyTranslation?
    /// True while the user speaks the language the other side hears, with Polish off: there is nothing to
    /// translate, so their own voice goes through as it is. Without this the other side heard silence: on a
    /// clinic call in English the receptionist kept saying "I can't hear you" (LESSONS #49).
    var passingOwnVoice = false {
        didSet { if passingOwnVoice != oldValue { applyOriginalVoiceLevel() } }
    }
    /// Where the microphone's audio is mixed into the speech output, read on the capture thread.
    @ObservationIgnored let passThroughSlot = PassThroughSlot()
    /// Keeps spoken translations in order even when translations finish out of order.
    @ObservationIgnored let speakingQueue = SpeechQueue()
    /// What was recently said to the other side, so the microphone hearing it back (their phone's speaker in the
    /// same room, say) isn't transcribed as someone talking and translated again.
    @ObservationIgnored var spokenRecently = RecentSpeech()
    /// Reads the other side's translated words to the user while recording; set in tests to observe it.
    var listener: (any Speaking)?
    /// Keeps what is read to the user in order.
    @ObservationIgnored let readingQueue = SpeechQueue()
    /// What was recently read to the user, so the microphone picking it up from the speakers isn't sent on.
    @ObservationIgnored var readAloudRecently = RecentSpeech()
    var pipelineStart = Date.now
    /// The current recording's run number. Each start adds a run to the transcript, and the transcript can't
    /// change while recording, so this is always the transcript's latest run (it used to be a second copy).
    var run: Int { session.runs }
    var microphone: MicrophoneCapture?
    var systemAudio: SystemAudioCapture?
    var pendingSave: Task<Void, Never>?

    /// Show a Chinese translation under each paragraph.
    var showTranslation: Bool {
        didSet {
            defaults.set(showTranslation, forKey: "translateToChinese")
            translationError = nil
            translationNeedsLanguagePacks = false
            translationPausedUntil = .distantPast
            translatePending()
            translatePreviews()
        }
    }
    var translationError: String?
    /// The error is Apple's translation language packs missing, which the user fixes in System Settings.
    var translationNeedsLanguagePacks = false
    /// The language translations are written in.
    var translationTarget: TranscriptionLanguage {
        didSet {
            defaults.set(translationTarget.rawValue, forKey: "translationTarget")
            previewTranslations.removeAll()
            heldTranslations.removeAll()
            translationPausedUntil = .distantPast
            translatePending()
            translatePreviews()
        }
    }

    /// The floating subtitle window.
    var showSubtitles: Bool {
        didSet {
            defaults.set(showSubtitles, forKey: "showSubtitles")
            applySubtitleVisibility()
        }
    }
    /// Locked subtitles let clicks through to the video under them (and can't be dragged or resized). Kept
    /// across launches like the other subtitle settings; the menu bar can always unlock them.
    var subtitlesLocked: Bool {
        didSet {
            defaults.set(subtitlesLocked, forKey: "subtitlesLocked")
            SubtitlePanelController.shared.setLocked(subtitlesLocked)
        }
    }
    /// Off by default: sharing the screen in a meeting, recording it or taking a screenshot leaves the subtitles
    /// out, so the other side doesn't see them.
    var subtitlesVisibleWhenSharing: Bool {
        didSet {
            defaults.set(subtitlesVisibleWhenSharing, forKey: "subtitlesVisibleWhenSharing")
            SubtitlePanelController.shared.setVisibleWhenSharing(subtitlesVisibleWhenSharing)
        }
    }
    let translator: any Translating
    /// Translates what Speak to Meeting says, on its own sessions: behind the transcript's queue (live text is
    /// retranslated as it changes) a sentence to be spoken waited seconds (LESSONS #37).
    let speechTranslator: any Translating
    let speechPolisher: any SpeechPolishing
    private let summarizer: any Summarizing
    let fileTranscriber: any FileTranscribing
    private let answerer: any TranscriptAnswering
    /// True while a question about the transcript is being answered.
    var isAnswering = false
    /// Questions asked across all transcripts (the Ask All Transcripts window).
    var libraryChat: [LibraryChatMessage] = []
    var isAskingLibrary = false
    /// Replaced in tests.
    @ObservationIgnored var libraryAnswerer: (any LibraryAnswering)?
    var importTask: Task<Void, Never>?
    /// Drawing subtitles into a video (`makeSubtitledVideo`).
    var videoTask: Task<(any Error)?, Never>?
    /// True while an audio or video file is being transcribed, or subtitles drawn into a video: work Cancel stops.
    var isImporting: Bool { importTask != nil || downloadTask != nil || videoTask != nil }
    /// Progress of the summary being made, e.g. "2/5"; nil when not summarizing.
    var summaryProgress: String?
    var summaryError: String?
    var isSummarizing: Bool { summaryProgress != nil }
    var translating: Set<TranscriptEntry.ID> = []

    /// Where settings are kept; tests pass their own so they don't share settings.
    @ObservationIgnored let defaults: UserDefaults
    /// Features kept out of the menus until they have been tried in real use (BACKLOG 13). Shown after
    /// `defaults write com.luli.Earshot previewFeatures -bool YES`; tests set the key in their `MemoryDefaults`.
    @ObservationIgnored let previewFeatures: Bool
    static let previewFeaturesKey = "previewFeatures"

    init(defaults: UserDefaults = .standard, library: SessionLibrary, translator: any Translating = AppleTranslator(),
         speechTranslator: (any Translating)? = nil, speechPolisher: any SpeechPolishing = OnDevicePolisher(),
         summarizer: any Summarizing = OnDeviceSummarizer(), voiceStore: VoiceProfileStore = VoiceProfileStore(),
         fileTranscriber: any FileTranscribing = FileTranscriber(), answerer: any TranscriptAnswering = OnDeviceAnswerer(),
         calendar: any MeetingCalendar = EventKitCalendar(), voiceLibrary: VoiceLibrary? = nil,
         embedder: any VoiceEmbedding = WeSpeakerEmbedder.shared,
         speakerAudio: any SpeakerAudioReading = RecordedSpeakerAudio(),
         downloader: any MediaDownloading = YTDLPDownloader(),
         systemInputControl: any SystemInputControlling = CoreAudioSystemInput()) {
        self.downloader = downloader
        self.calendar = calendar
        self.voiceLibrary = voiceLibrary ?? VoiceLibrary()
        self.embedder = embedder
        self.speakerAudio = speakerAudio
        self.defaults = defaults
        let previewFeatures = defaults.bool(forKey: Self.previewFeaturesKey)
        self.previewFeatures = previewFeatures
        self.recognizeVoices = defaults.object(forKey: "recognizeVoices") as? Bool ?? true
        self.notesFolder = defaults.string(forKey: "notesFolder")
        self.polishWithClaude = defaults.bool(forKey: "polishWithClaude")
        self.useClaudeForAI = defaults.bool(forKey: "useClaudeForAI")
        self.aiBackend = AIBackend(rawValue: defaults.string(forKey: "aiBackend") ?? "") ?? .apiKey
        self.claudeModel = ClaudeClient.Model(rawValue: defaults.string(forKey: "claudeModel") ?? "") ?? .sonnet
        self.autoStopMinutes = defaults.object(forKey: "autoStopMinutes") as? Int ?? 15
        self.summaryStyle = SummaryStyle(rawValue: defaults.string(forKey: "summaryStyle") ?? "") ?? .general
        self.summarizeWhenDone = defaults.object(forKey: "summarizeWhenDone") as? Bool ?? true
        self.nameFromCalendar = defaults.bool(forKey: "nameFromCalendar")
        self.wordReplacements = WordReplacements.load(from: defaults)
        self.removeSpeakerEcho = defaults.object(forKey: "removeSpeakerEcho") as? Bool ?? true
        self.microphoneUID = defaults.string(forKey: "microphoneUID")
        self.systemAudioApp = defaults.string(forKey: "systemAudioApp")
        self.languageChoice = TranscriptionLanguage(rawValue: defaults.string(forKey: "language") ?? "")
        let savedAutomatic = (defaults.stringArray(forKey: "automaticLanguages") ?? []).compactMap(TranscriptionLanguage.init(rawValue:))
        self.automaticLanguages = savedAutomatic.isEmpty ? TranscriptionLanguage.defaultAutomaticLanguages() : savedAutomatic
        self.detectedLanguage = TranscriptionLanguage(rawValue: defaults.string(forKey: "detectedLanguage") ?? "")
        self.saveAudio = defaults.object(forKey: "saveAudio") as? Bool ?? true
        self.saveAudioWhenSpeaking = defaults.object(forKey: "saveAudioWhenSpeaking") as? Bool ?? true
        self.keepRecordingsDays = defaults.integer(forKey: "keepRecordingsDays")
        self.checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        self.codexModel = defaults.string(forKey: "codexModel") ?? ""
        let modelSource = ModelSource(rawValue: defaults.string(forKey: ModelSource.key) ?? "") ?? .automatic
        self.modelSource = modelSource
        ModelSource.apply(modelSource)
        self.detectMeetings = defaults.object(forKey: "detectMeetings") as? Bool ?? true
        self.allowLinkControl = defaults.bool(forKey: "allowLinkControl")
        self.speakTranslation = defaults.bool(forKey: "speakTranslation")
        self.spokenLanguage = TranscriptionLanguage(rawValue: defaults.string(forKey: "spokenLanguage") ?? "") ?? .english
        self.speechOutputUID = defaults.string(forKey: "speechOutputUID")
        // Before 0.9 a chosen system voice was stored by identifier; any such choice means "the system voice".
        self.useSystemVoice = defaults.bool(forKey: "useSystemVoice") || defaults.string(forKey: "speechVoiceID") != nil
        defaults.removeObject(forKey: "speechVoiceID")
        self.naturalVoice = NaturalVoice(rawValue: defaults.string(forKey: "naturalVoice") ?? "") ?? .female
        self.sendOriginalVoice = defaults.bool(forKey: "sendOriginalVoice")
        self.readOtherSideAloud = defaults.bool(forKey: "readOtherSideAloud")
        self.polishSpeech = previewFeatures && defaults.bool(forKey: "polishSpeech")   // a hidden switch mustn't act
        self.switchSystemMicrophone = defaults.bool(forKey: "switchSystemMicrophone")
        self.systemInput = SystemInputSwitcher(system: systemInputControl, defaults: defaults)
        self.showTranslation = defaults.bool(forKey: "translateToChinese")
        self.translationTarget = TranscriptionLanguage(rawValue: defaults.string(forKey: "translationTarget") ?? "") ?? .chinese
        self.showSubtitles = defaults.bool(forKey: "showSubtitles")
        self.subtitlesLocked = defaults.bool(forKey: "subtitlesLocked")
        self.subtitlesVisibleWhenSharing = defaults.bool(forKey: "subtitlesVisibleWhenSharing")
        self.showRecordingBar = defaults.object(forKey: "showRecordingBar") as? Bool ?? true
        self.library = library
        self.translator = translator
        self.speechTranslator = speechTranslator ?? (translator is AppleTranslator ? AppleTranslator() : translator)
        self.speechPolisher = speechPolisher
        self.summarizer = summarizer
        self.fileTranscriber = fileTranscriber
        self.answerer = answerer
        self.voiceStore = voiceStore
        voiceProfile = voiceStore.load()
        libraryChat = LibraryChatStore(libraryDirectory: library.directory).load()
        makePolisher = { [weak self] in
            guard let self, let client = self.aiClient else { return nil }
            return ClaudePolisher(client: client)
        }
        // A previous run that crashed or quit mid-meeting may have left BlackHole as the system microphone.
        systemInput.restoreSaved()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.systemInput.release() } }
    }
    // MARK: - Voices

    /// Seconds of a speaker's audio used for a voiceprint, and the least speech that gives a reliable one.
    static let voiceSampleSeconds = 30.0
    static let minimumVoiceSpeech = 3.0

    /// Characters a new speaker must have said before each attempt to recognize them while recording;
    /// later attempts have more audio to go on.
    static let liveRecognitionSteps = [60, 200, 500]
    @ObservationIgnored var liveRecognitionAttempts: [SpeakerKey: Int] = [:]
    // MARK: - Calendar and meetings

    let calendar: any MeetingCalendar

    /// Invited people's names not yet given to a speaker.
    var suggestedSpeakerNames: [String] {
        let used = Set(session.speakers.values.compactMap(\.name))
        return (session.attendees ?? []).filter { !used.contains($0) }
    }

    /// Replaces the meeting prompt window, in tests.
    @ObservationIgnored var presentMeetingPrompt: ((MeetingDetector.Suggestion) -> Void)?

    /// The latest prompt, for tests and the menu bar.
    var meetingSuggestion: MeetingDetector.Suggestion?
    // MARK: - Importing files

    /// " (2 of 5)" while importing several files.
    var queueSuffix: String {
        importQueue.map { String(localized: " (\($0.position) of \($0.total))") } ?? ""
    }

    @ObservationIgnored let downloader: any MediaDownloading
    var downloadTask: Task<(title: String, file: URL), Error>?

    /// Files still to import after the current one, as (position, total), when importing several.
    var importQueue: (position: Int, total: Int)?
    @ObservationIgnored var autoSummary: Task<Void, Never>?
    // MARK: - Recording state

    var isRunning: Bool { status == .running }

    /// While paused the sources stay open, so speakers keep their labels, but no audio is used: nothing is
    /// transcribed or recorded, and the transcript's clock skips the pause.
    var isPaused = false
    @ObservationIgnored let pauseFlag = PauseFlag()
    var isBusy: Bool { if case .preparing = status { true } else { false } }
    /// Switching or deleting transcripts is only allowed while nothing is recording.
    var isIdle: Bool { !isRunning && !isBusy }
    // MARK: - Editing
    //
    // Every edit can be undone with ⌘Z. Undo restores just the paragraphs and speakers the edit touched,
    // so paragraphs that arrived since (while recording) are kept.

    /// The window's undo manager, set by the main view.
    @ObservationIgnored var undoManager: UndoManager?

    /// The state of some paragraphs and speakers; nil means "did not exist".
    struct EditSnapshot {
        let sessionID: UUID
        let entries: [TranscriptEntry.ID: (index: Int, entry: TranscriptEntry)?]
        let speakers: [SpeakerKey: Speaker?]
    }
    // MARK: - Summary

    /// Transcripts shorter than this many characters are not summarized automatically.
    static let minimumCharactersToSummarize = 200

    /// Set when the style changes while a summary is being written, so it is written again afterwards.
    @ObservationIgnored var resummarizeWhenDone = false
    // MARK: - Translation

    /// Paragraphs per Claude request, and earlier paragraphs sent along as context.
    static let polishBatch = 8
    static let polishContext = 6
}

/// A switch the capture threads read to drop audio while paused.
final class PauseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// A committed sentence's rough translation, standing in until its paragraph is translated.
struct HeldTranslation: Equatable {
    var text: String
    var since: Date
}
