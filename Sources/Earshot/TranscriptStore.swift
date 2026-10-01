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

    /// The same speaker continues one paragraph unless they pause longer than this…
    private static let paragraphGap: TimeInterval = 10
    /// …or the paragraph gets this long. Long paragraphs are hard to read, and every new sentence makes the
    /// whole paragraph be translated again.
    static let maxParagraphCharacters = 600
    static let maxParagraphDuration: TimeInterval = 90

    private static let saveDelay: Duration = .seconds(1)

    let library: SessionLibrary
    var status: Status = .idle
    private(set) var session = TranscriptSession() {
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
            return findTool(.codex).map { CommandLineCompleter(tool: .codex, executable: $0) }
        }
    }
    private var activeSummarizer: any Summarizing {
        guard useClaudeForAI, let client = aiClient else { return summarizer }
        return ClaudeSummarizer(client: client)
    }
    /// Replaced in tests.
    @ObservationIgnored var chapterTitler: (any ChapterTitling)?
    private var activeChapterTitler: any ChapterTitling {
        if let chapterTitler { return chapterTitler }
        guard useClaudeForAI, let client = aiClient else { return OnDeviceChapterTitler() }
        return ClaudeChapterTitler(client: client)
    }

    // MARK: - Speaking coach

    /// Replaced in tests.
    @ObservationIgnored var speakingCoach: (any SpeakingCoaching)?
    private(set) var isCoaching = false
    private(set) var coachingError: String?

    /// The speaker to coach by default: the user's own voice if recognized, else whoever spoke most into
    /// the microphone, else whoever spoke most.
    var defaultCoachedSpeaker: SpeakerKey? {
        if let me = session.speakers.first(where: { $0.value.isMe == true })?.key { return me }
        let counts = Dictionary(session.entries.map { ($0.speaker, $0.text.count) }, uniquingKeysWith: +)
        return counts.filter { $0.key.source == .microphone }.max { $0.value < $1.value }?.key
            ?? counts.max { $0.value < $1.value }?.key
    }

    /// Reviews how `speaker` spoke and saves the feedback with the transcript.
    func coach(_ speaker: SpeakerKey) async {
        guard !isCoaching else { return }
        let entries = session.entries.filter { $0.speaker == speaker && !$0.text.isEmpty }
        guard !entries.isEmpty else { return }
        let sessionID = session.id
        let name = session.speaker(for: speaker).displayName
        // The language the speaker used most.
        let counts = Dictionary(entries.map { ($0.language, $0.text.count) }, uniquingKeysWith: +)
        let spoken: TranscriptionLanguage = counts.max { $0.value < $1.value }?.key ?? .english
        let feedbackLanguage = translationTarget   // explanations in the language the user reads
        let coach = speakingCoach ?? (aiClient.map { AISpeakingCoach(client: $0) } ?? OnDeviceSpeakingCoach())
        isCoaching = true
        coachingError = nil
        defer { isCoaching = false }
        do {
            let reply = try await coach.review(entries.map { $0.displayText(clean: true) }, speaker: name,
                                               spoken: spoken, feedback: feedbackLanguage)
            guard var feedback = SpeakingFeedback.parse(reply, speakerName: name, paragraphCount: entries.count) else {
                throw ClaudeClient.APIError(status: 200, message: String(localized: "unreadable answer"))
            }
            guard session.id == sessionID else { return }
            feedback.spokenLanguage = spoken
            session.coaching = feedback
            saveNow()
        } catch {
            coachingError = error.localizedDescription
        }
    }

    /// Adds chapter titles to the summary of a long transcript; quietly does nothing if titling fails.
    private func addChapters(sessionID: UUID) async {
        let sections = ChapterSplitter.sections(of: session)
        guard !sections.isEmpty else { return }
        let texts = sections.map { ChapterSplitter.text(of: $0, in: session) }
        guard let titles = try? await activeChapterTitler.titles(for: texts, in: translationTarget),
              titles.count == sections.count, session.id == sessionID, session.summary != nil else { return }
        session.summary?.chapters = zip(sections, titles).compactMap { section, title in
            guard let first = section.first, !title.isEmpty else { return nil }
            return Chapter(entryID: first.id, title: title)
        }
        saveNow()
    }

    private var activeAnswerer: any TranscriptAnswering {
        guard useClaudeForAI, let client = aiClient else { return answerer }
        return ClaudeAnswerer(client: client)
    }
    /// How Claude is reached; tests answer from a stub.
    @ObservationIgnored var claudeSession: URLSession = .shared
    var claudeModel: ClaudeClient.Model {
        didSet { defaults.set(claudeModel.rawValue, forKey: "claudeModel") }
    }
    /// The Anthropic API key (kept in the keychain by Settings); nil when none is set.
    var claudeAPIKey: String?
    /// Makes the polisher; replaced in tests.
    @ObservationIgnored var makePolisher: () -> (any TranslationPolishing)? = { nil }
    @ObservationIgnored private var polishing: Set<TranscriptEntry.ID> = []
    /// After a failed request, polishing pauses for a minute instead of failing on every new paragraph.
    @ObservationIgnored private var polishPausedUntil = Date.distantPast

    /// Learn the voices of people you name, and name them in new transcripts.
    var recognizeVoices: Bool {
        didSet { defaults.set(recognizeVoices, forKey: "recognizeVoices") }
    }
    let voiceLibrary: VoiceLibrary
    private let embedder: any VoiceEmbedding
    private let speakerAudio: any SpeakerAudioReading

    /// Stop recording after this many minutes without speech; 0 means never.
    var autoStopMinutes: Int {
        didSet { defaults.set(autoStopMinutes, forKey: "autoStopMinutes") }
    }
    /// When something was last heard while recording.
    private(set) var lastActivity = Date.now
    /// True when the last recording stopped by itself because nobody spoke.
    private(set) var stoppedForSilence = false
    @ObservationIgnored private var silenceWatch: Task<Void, Never>?

    /// How loud each source is right now, 0–1, while recording.
    private(set) var levels: [AudioSource: Float] = [:]
    @ObservationIgnored private var levelWatch: Task<Void, Never>?

    /// Whole seconds recorded so far, for the menu bar; changes once a second while recording.
    private(set) var elapsedSeconds = 0

    /// Samples each pipeline's loudness ten times a second for the meters, and keeps the elapsed time.
    private func watchLevels() {
        levelWatch?.cancel()
        levelWatch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isPaused { self.levels = self.pipelines.mapValues(\.level) }
                let elapsed = Int(Date.now.timeIntervalSince(self.pipelineStart))
                if elapsed != self.elapsedSeconds { self.elapsedSeconds = elapsed }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// When the current recording started; nil when not recording.
    var recordingStartedAt: Date? { isRunning ? pipelineStart : nil }

    /// True when nothing has been heard for `autoStopMinutes`.
    func isSilentTooLong(now: Date = .now) -> Bool {
        autoStopMinutes > 0 && now.timeIntervalSince(lastActivity) >= Double(autoStopMinutes) * 60
    }

    func markStoppedForSilence() { stoppedForSilence = true }

    private func watchForSilence() {
        silenceWatch?.cancel()
        silenceWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, self.isRunning else { return }
                if self.isPaused { self.lastActivity = .now; continue }
                if self.isSilentTooLong() {
                    Log.recording.info("Stopping after \(self.autoStopMinutes) minutes without speech")
                    await self.stop()
                    self.markStoppedForSilence()
                    return
                }
            }
        }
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
    /// How long microphone text waits for system audio's copy of the same words, which may commit later.
    var echoHoldSeconds: TimeInterval = 2.5
    private var heldMicrophonePieces: [(piece: SourcePipeline.Piece, time: Date)] = []
    private var echoFlush: Task<Void, Never>?

    private var isFilteringEcho: Bool { removeSpeakerEcho && systemAudioActive }

    /// Live previews, minus microphone text that is just the speakers' sound.
    var visiblePreviews: [AudioSource: String] {
        guard isFilteringEcho, let microphone = previews[.microphone], !microphone.isEmpty else { return previews }
        let system = recentSystemText(around: .now) + " " + (previews[.system] ?? "")
        guard EchoFilter.isEcho(microphone, of: system) else { return previews }
        var visible = previews
        visible[.microphone] = nil
        return visible
    }
    /// Rough Chinese for the grey live text, replaced by the paragraph's translation once it is committed.
    private(set) var previewTranslations: [AudioSource: String] = [:]
    private var previewsTranslating: Set<AudioSource> = []
    var captureMicrophone = true
    /// The microphone the user picked, by device UID; nil picks automatically (see `AudioInputDevices.choose`).
    var microphoneUID: String? {
        didSet { defaults.set(microphoneUID, forKey: "microphoneUID") }
    }
    var captureSystemAudio = true
    /// Capture system audio from one app only (bundle ID); nil takes every app.
    var systemAudioApp: String? {
        didSet { defaults.set(systemAudioApp, forKey: "systemAudioApp") }
    }
    /// The language picked in the menu; nil detects it automatically, sentence by sentence.
    var languageChoice: TranscriptionLanguage? {
        didSet { defaults.set(languageChoice?.rawValue ?? "automatic", forKey: "language") }
    }
    /// What automatic detection last heard; the next automatic recording's preview starts in it.
    private(set) var detectedLanguage: TranscriptionLanguage? {
        didSet { defaults.set(detectedLanguage?.rawValue, forKey: "detectedLanguage") }
    }
    /// The language being spoken now, as far as Earshot knows.
    var language: TranscriptionLanguage { languageChoice ?? detectedLanguage ?? .english }

    private var pipelines: [AudioSource: SourcePipeline] = [:]

    /// The user's voice, used to label their microphone speech in every recording.
    private(set) var voiceProfile: VoiceProfile?
    private let voiceStore: VoiceProfileStore
    /// The microphone diarizer's slot for the user's voice in the current run.
    var microphoneMeSlot: Int?
    /// Keep each recording's audio so transcripts can be played back.
    var saveAudio: Bool {
        didSet { defaults.set(saveAudio, forKey: "saveAudio") }
    }
    /// Days to keep recordings; 0 keeps them forever.
    var keepRecordingsDays: Int {
        didSet {
            defaults.set(keepRecordingsDays, forKey: "keepRecordingsDays")
            deleteOldRecordings()
        }
    }

    /// Applies `keepRecordingsDays`, sparing the open transcript.
    func deleteOldRecordings(now: Date = .now) {
        guard keepRecordingsDays > 0 else { return }
        library.deleteRecordings(recordedBefore: now.addingTimeInterval(-Double(keepRecordingsDays) * 86_400), except: session.id)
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
    private var meetingDetector = MeetingDetector()
    private var meetingWatch: Task<Void, Never>?

    /// Shows the welcome sheet: on first launch, or from the Help menu.
    var showWelcome = Welcome.shouldShow()
    /// Asks for a video link to transcribe (File → Transcribe from Link).
    var showLinkPrompt = false

    // MARK: Spoken translation settings

    /// Speak the user's own words, translated, into a meeting app's microphone (see `SpeechOutput`).
    var speakTranslation: Bool {
        didSet { defaults.set(speakTranslation, forKey: "speakTranslation") }
    }
    /// The language the other side hears.
    var spokenLanguage: TranscriptionLanguage {
        didSet {
            defaults.set(spokenLanguage.rawValue, forKey: "spokenLanguage")
            if oldValue != spokenLanguage { speechVoiceID = nil }   // voices are per language
        }
    }
    /// Output device by UID; nil picks a virtual device such as BlackHole.
    var speechOutputUID: String? {
        didSet { defaults.set(speechOutputUID, forKey: "speechOutputUID") }
    }
    /// Voice by identifier, for `spokenLanguage`; nil uses the best installed voice.
    var speechVoiceID: String? {
        didSet { defaults.set(speechVoiceID, forKey: "speechVoiceID") }
    }
    /// Also send the user's own voice, so words already in `spokenLanguage` get through too.
    var sendOriginalVoice: Bool {
        didSet {
            defaults.set(sendOriginalVoice, forKey: "sendOriginalVoice")
            speechOutput?.originalVolume = sendOriginalVoice ? Self.originalVoiceVolume : 0
        }
    }
    private static let originalVoiceVolume: Float = 0.35
    private(set) var speechError: String?
    /// Plays the spoken translation while recording; set in tests to observe what would be said.
    var speaker: (any Speaking)?
    private var speechOutput: SpeechOutput?
    /// Keeps spoken translations in order even when translations finish out of order.
    private var speakingChain: Task<Void, Never>?
    private var pipelineStart = Date.now
    private var run = 0
    private var microphone: MicrophoneCapture?
    private var systemAudio: SystemAudioCapture?
    private var pendingSave: Task<Void, Never>?

    /// Show a Chinese translation under each paragraph.
    var showTranslation: Bool {
        didSet {
            defaults.set(showTranslation, forKey: "translateToChinese")
            translationError = nil
            translatePending()
            translatePreviews()
        }
    }
    private(set) var translationError: String?
    /// The language translations are written in.
    var translationTarget: TranscriptionLanguage {
        didSet {
            defaults.set(translationTarget.rawValue, forKey: "translationTarget")
            previewTranslations.removeAll()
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

    /// Shows or hides the floating subtitles to match `showSubtitles`. Lives here rather than in a view
    /// because subtitles can be toggled from the menu bar or a shortcut while the main window is closed.
    func applySubtitleVisibility() {
        if showSubtitles {
            SubtitlePanelController.shared.show(store: self)
        } else {
            SubtitlePanelController.shared.hide()
        }
    }
    private let translator: any Translating
    private let summarizer: any Summarizing
    private let fileTranscriber: any FileTranscribing
    private let answerer: any TranscriptAnswering
    /// True while a question about the transcript is being answered.
    private(set) var isAnswering = false
    private var importTask: Task<Void, Never>?
    /// True while an audio or video file is being transcribed.
    var isImporting: Bool { importTask != nil || downloadTask != nil }
    /// Progress of the summary being made, e.g. "2/5"; nil when not summarizing.
    private(set) var summaryProgress: String?
    private(set) var summaryError: String?
    var isSummarizing: Bool { summaryProgress != nil }
    private var translating: Set<TranscriptEntry.ID> = []

    /// Where settings are kept; tests pass their own so they don't share settings.
    @ObservationIgnored let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, library: SessionLibrary, translator: any Translating = AppleTranslator(),
         summarizer: any Summarizing = OnDeviceSummarizer(), voiceStore: VoiceProfileStore = VoiceProfileStore(),
         fileTranscriber: any FileTranscribing = FileTranscriber(), answerer: any TranscriptAnswering = OnDeviceAnswerer(),
         calendar: any MeetingCalendar = EventKitCalendar(), voiceLibrary: VoiceLibrary? = nil,
         embedder: any VoiceEmbedding = WeSpeakerEmbedder.shared,
         speakerAudio: any SpeakerAudioReading = RecordedSpeakerAudio(),
         downloader: any MediaDownloading = YTDLPDownloader()) {
        self.downloader = downloader
        self.calendar = calendar
        self.voiceLibrary = voiceLibrary ?? VoiceLibrary()
        self.embedder = embedder
        self.speakerAudio = speakerAudio
        self.defaults = defaults
        self.recognizeVoices = defaults.object(forKey: "recognizeVoices") as? Bool ?? true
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
        self.detectedLanguage = TranscriptionLanguage(rawValue: defaults.string(forKey: "detectedLanguage") ?? "")
        self.saveAudio = defaults.object(forKey: "saveAudio") as? Bool ?? true
        self.keepRecordingsDays = defaults.integer(forKey: "keepRecordingsDays")
        self.detectMeetings = defaults.object(forKey: "detectMeetings") as? Bool ?? true
        self.speakTranslation = defaults.bool(forKey: "speakTranslation")
        self.spokenLanguage = TranscriptionLanguage(rawValue: defaults.string(forKey: "spokenLanguage") ?? "") ?? .english
        self.speechOutputUID = defaults.string(forKey: "speechOutputUID")
        self.speechVoiceID = defaults.string(forKey: "speechVoiceID")
        self.sendOriginalVoice = defaults.bool(forKey: "sendOriginalVoice")
        self.showTranslation = defaults.bool(forKey: "translateToChinese")
        self.translationTarget = TranscriptionLanguage(rawValue: defaults.string(forKey: "translationTarget") ?? "") ?? .chinese
        self.showSubtitles = defaults.bool(forKey: "showSubtitles")
        self.library = library
        self.translator = translator
        self.summarizer = summarizer
        self.fileTranscriber = fileTranscriber
        self.answerer = answerer
        self.voiceStore = voiceStore
        voiceProfile = voiceStore.load()
        makePolisher = { [weak self] in
            guard let self, let client = self.aiClient else { return nil }
            return ClaudePolisher(client: client)
        }
    }

    // MARK: - Voices

    /// Seconds of a speaker's audio used for a voiceprint, and the least speech that gives a reliable one.
    static let voiceSampleSeconds = 30.0
    static let minimumVoiceSpeech = 3.0

    /// A voiceprint of what `key` said in the open transcript, if there is enough saved audio.
    private func voiceprint(of key: SpeakerKey, in session: TranscriptSession) async -> [Float]? {
        guard let samples = await speakerAudio.samples(of: key, in: session, audioDirectory: library.audioDirectory(for: session.id),
                                                       maxSeconds: Self.voiceSampleSeconds),
              VoiceProfile.speechSeconds(in: samples) >= Self.minimumVoiceSpeech else { return nil }
        do {
            return try await embedder.embedding(of: samples)
        } catch {
            Log.models.error("Voiceprint failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Characters a new speaker must have said before each attempt to recognize them while recording;
    /// later attempts have more audio to go on.
    static let liveRecognitionSteps = [60, 200, 500]
    @ObservationIgnored private var liveRecognitionAttempts: [SpeakerKey: Int] = [:]

    /// While recording, tries to name a new speaker whose voice is known, a few times as they say more.
    private func recognizeWhileRecording(_ key: SpeakerKey) {
        guard recognizeVoices, !voiceLibrary.voices.isEmpty, session.speakers[key]?.name == nil,
              session.speakers[key]?.isMe != true else { return }
        let attempts = liveRecognitionAttempts[key, default: 0]
        guard attempts < Self.liveRecognitionSteps.count else { return }
        let said = session.entries.reduce(0) { $0 + ($1.speaker == key ? $1.text.count : 0) }
        guard said >= Self.liveRecognitionSteps[attempts], let pipeline = pipelines[key.source] else { return }
        liveRecognitionAttempts[key] = attempts + 1
        let samples = pipeline.audio(ofSpeaker: key.slot, maxSeconds: Self.voiceSampleSeconds)
        Task { await recognize(key, from: samples) }
    }

    /// Names `key` after the known person whose voice matches `samples`, unless they are named by now
    /// or that person already has a speaker in this transcript.
    func recognize(_ key: SpeakerKey, from samples: [Float]) async {
        guard VoiceProfile.speechSeconds(in: samples) >= Self.minimumVoiceSpeech else { return }
        let sessionID = session.id
        guard let embedding = try? await embedder.embedding(of: samples),
              let match = voiceLibrary.match(embedding),
              session.id == sessionID, session.speakers[key]?.name == nil,
              !session.speakers.values.contains(where: { $0.name == match.voice.name }) else { return }
        session.speakers[key]?.name = match.voice.name
        Log.recording.info("Recognized a speaker by voice while recording")
        scheduleSave()
    }

    /// Learns the voice of a speaker the user just named.
    func rememberVoice(of key: SpeakerKey, as name: String) async {
        guard recognizeVoices, session.speakers[key]?.isMe != true,
              let embedding = await voiceprint(of: key, in: session) else { return }
        voiceLibrary.remember(name, embedding: embedding)
        Log.recording.info("Remembered a voice (\(self.voiceLibrary.voices.count) known)")
    }

    /// Names unnamed speakers in the open transcript whose voices are known. Each known person is given
    /// to at most one speaker (the closest), and never to someone already named in this transcript.
    func recognizeKnownVoices() async {
        guard recognizeVoices, !voiceLibrary.voices.isEmpty else { return }
        let snapshot = session
        var candidates: [(key: SpeakerKey, name: String, similarity: Float)] = []
        for (key, speaker) in snapshot.speakers where speaker.name == nil && speaker.isMe != true {
            guard let embedding = await voiceprint(of: key, in: snapshot),
                  let match = voiceLibrary.match(embedding) else { continue }
            candidates.append((key, match.voice.name, match.similarity))
        }
        guard session.id == snapshot.id else { return }
        var used = Set(session.speakers.values.compactMap(\.name))
        var named = 0
        for candidate in candidates.sorted(by: { $0.similarity > $1.similarity })
        where !used.contains(candidate.name) && session.speakers[candidate.key]?.name == nil {
            session.speakers[candidate.key]?.name = candidate.name
            used.insert(candidate.name)
            named += 1
        }
        if named > 0 {
            Log.recording.info("Recognized \(named) speakers by voice")
            scheduleSave()
        }
    }

    // MARK: - Calendar

    private let calendar: any MeetingCalendar

    /// Titles a new transcript after the meeting going on now and remembers who was invited.
    func nameAfterCalendarMeeting(at date: Date = .now) {
        guard nameFromCalendar, session.name == nil else { return }
        let sessionID = session.id
        Task {
            let meetings = await calendar.meetings(around: date)
            guard let meeting = CalendarMatcher.meeting(at: date, in: meetings),
                  session.id == sessionID, session.name == nil else { return }
            session.name = meeting.title
            session.attendees = meeting.attendees.isEmpty ? nil : meeting.attendees
            Log.recording.info("Named the transcript after a calendar meeting with \(meeting.attendees.count) attendees")
            scheduleSave()
        }
    }

    /// Invited people's names not yet given to a speaker.
    var suggestedSpeakerNames: [String] {
        let used = Set(session.speakers.values.compactMap(\.name))
        return (session.attendees ?? []).filter { !used.contains($0) }
    }

    // MARK: - Questions

    /// Asks a question about the open transcript; the answer is saved with it.
    /// Asks for a summary of the last few minutes, for catching up after drifting off in a meeting.
    func catchUp(minutes: Int = 5) async {
        await ask(String(localized: "What was said in the last \(minutes) minutes?"),
                  lines: TranscriptContext.recentLines(for: session, minutes: minutes))
    }

    func ask(_ question: String, lines: [String]? = nil) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering, !session.entries.isEmpty else { return }
        let sessionID = session.id
        let message = ChatMessage(question: question, answer: "")
        session.chat = (session.chat ?? []) + [message]
        isAnswering = true
        defer { isAnswering = false }
        let answer: String
        do {
            answer = try await activeAnswerer.answer(question, lines: lines ?? TranscriptContext.lines(for: session))
        } catch {
            answer = "⚠️ " + error.localizedDescription
        }
        guard session.id == sessionID, let index = session.chat?.firstIndex(where: { $0.id == message.id }) else { return }
        session.chat?[index].answer = answer
        saveNow()
    }

    func clearChat() {
        session.chat = nil
        scheduleSave()
    }

    // MARK: - Meetings

    /// Polls which apps use the microphone every few seconds and shows a prompt when a meeting starts or ends.
    func watchForMeetings() {
        guard detectMeetings, meetingWatch == nil else { return }
        meetingWatch = Task { [weak self] in
            while !Task.isCancelled, let self {
                self.checkForMeeting(recordingApps: AudioProcesses.recordingApps())
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// One detection step; separate from polling so it can be tested.
    func checkForMeeting(recordingApps: Set<String>) {
        guard detectMeetings,
              let suggestion = meetingDetector.update(recordingApps: recordingApps, isRecording: isRunning || isBusy)
        else { return }
        meetingSuggestion = suggestion
        if let presentMeetingPrompt {
            presentMeetingPrompt(suggestion)
        } else {
            MeetingPromptController.shared.show(suggestion, store: self)
        }
    }

    /// Replaces the meeting prompt window, in tests.
    @ObservationIgnored var presentMeetingPrompt: ((MeetingDetector.Suggestion) -> Void)?

    /// The latest prompt, for tests and the menu bar.
    private(set) var meetingSuggestion: MeetingDetector.Suggestion?

    func startForMeeting() async {
        meetingDetector.startedRecordingForMeeting()
        await start()
    }

    func dismissMeeting() {
        meetingDetector.dismiss()
    }

    // MARK: - Importing files

    /// Transcribes an audio or video file into a new transcript named after it.
    /// " (2 of 5)" while importing several files.
    private var queueSuffix: String {
        importQueue.map { " " + String(localized: "(\($0.position) of \($0.total))") } ?? ""
    }

    /// Transcribes an audio or video file into a new transcript; returns false if it couldn't start
    /// because Earshot was busy.
    @discardableResult
    func importFile(_ url: URL, name: String? = nil, link: URL? = nil, sessionID: UUID? = nil) async -> Bool {
        guard isIdle else { return false }
        saveNow()
        let name = name ?? url.deletingPathExtension().lastPathComponent
        var imported = TranscriptSession()
        if let sessionID { imported.id = sessionID }
        imported.name = name
        imported.sourceFile = url
        imported.sourceLink = link
        imported.startedAt = .now
        imported.runs = 1
        session = imported
        previews.removeAll()
        summaryError = nil
        run = 1
        pipelineStart = imported.startedAt ?? .now
        microphoneMeSlot = nil
        status = .preparing(String(localized: "Transcribing “\(name)”…") + queueSuffix)

        let choice = languageChoice
        let task = Task { [fileTranscriber] in
            do {
                let pieces = try await fileTranscriber.transcribe(url, language: choice) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isImporting else { return }
                        self.status = .preparing(String(localized: "Transcribing “\(name)”… \(Int(fraction * 100))%") + self.queueSuffix)
                    }
                }
                for piece in pieces { add(piece, from: .system) }
                Log.recording.info("Imported a file: \(pieces.count) pieces")
                if let language = pieces.last?.language, choice == nil { detectedLanguage = language }
                saveNow()
                translatePending()
                if recognizeVoices && !voiceLibrary.voices.isEmpty {
                    // Still busy: the first time, this also downloads the voice model.
                    status = .preparing(String(localized: "Recognizing voices…"))
                    await recognizeKnownVoices()
                }
                status = .idle
                autoSummary = summarizeIfWanted()
            } catch is CancellationError {
                status = .idle
            } catch {
                Log.recording.error("Import failed: \(error.localizedDescription, privacy: .public)")
                status = .failed(error.localizedDescription)
            }
        }
        importTask = task
        await task.value
        importTask = nil
        return true
    }

    /// Reports a model download in the status line while starting.
    private func modelProgress(_ model: String) -> ProgressHandler {
        { progress in
            let line = ModelLibrary.status(of: model, progress)
            Task { @MainActor [weak self] in
                guard let self, self.isBusy, !self.isImporting else { return }
                self.status = .preparing(line)
            }
        }
    }

    func cancelImport() {
        importQueue = nil
        importTask?.cancel()
        downloadTask?.cancel()
    }

    @ObservationIgnored let downloader: any MediaDownloading
    private var downloadTask: Task<(title: String, file: URL), Error>?

    /// Downloads a web video's audio with yt-dlp into the new transcript's folder (so it plays back and is
    /// deleted with the transcript), then transcribes it like an imported file.
    @discardableResult
    func importLink(_ link: URL) async -> Bool {
        guard isIdle else { return false }
        let id = UUID()
        let folder = library.audioDirectory(for: id)
        let site = link.host() ?? link.absoluteString
        status = .preparing(String(localized: "Downloading audio from \(site)…"))
        let downloader = self.downloader
        let task = Task {
            try await downloader.download(link, into: folder) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.downloadTask != nil else { return }
                    self.status = .preparing(String(localized: "Downloading audio from \(site)… \(Int(fraction * 100))%"))
                }
            }
        }
        downloadTask = task
        defer { downloadTask = nil }
        do {
            let (title, file) = try await task.value
            status = .idle
            return await importFile(file, name: title, link: link, sessionID: id)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: folder)
            status = .idle
        } catch {
            try? FileManager.default.removeItem(at: folder)
            Log.recording.error("Link download failed: \(error.localizedDescription, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
        return false
    }

    /// Files still to import after the current one, as (position, total), when importing several.
    private(set) var importQueue: (position: Int, total: Int)?
    @ObservationIgnored private var autoSummary: Task<Void, Never>?

    /// Imports files one after another, each into its own transcript. Cancelling stops the rest too.
    func importFiles(_ urls: [URL]) async {
        guard isIdle, !urls.isEmpty else { return }
        for (index, url) in urls.enumerated() {
            if index > 0 && importQueue == nil { break }   // cancelled
            importQueue = urls.count > 1 ? (index + 1, urls.count) : nil
            guard await importFile(url) else {
                Log.recording.error("Batch import stopped: Earshot was busy")
                break
            }
            await autoSummary?.value   // summarize this file before the next one replaces it
            autoSummary = nil
        }
        importQueue = nil
    }

    // MARK: - Voice profile

    func saveVoiceProfile(_ profile: VoiceProfile) throws {
        try voiceStore.save(profile)
        voiceProfile = profile
    }

    func renameVoiceProfile(to name: String) throws {
        guard var profile = voiceProfile else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        profile.name = trimmed.isEmpty ? "我" : trimmed
        try saveVoiceProfile(profile)
    }

    func forgetVoiceProfile() {
        voiceStore.delete()
        voiceProfile = nil
    }

    var isRunning: Bool { status == .running }

    /// While paused the sources stay open, so speakers keep their labels, but no audio is used: nothing is
    /// transcribed or recorded, and the transcript's clock skips the pause.
    private(set) var isPaused = false
    @ObservationIgnored private let pauseFlag = PauseFlag()

    func togglePause() {
        guard isRunning else { return }
        isPaused.toggle()
        pauseFlag.isOn = isPaused
        if isPaused {
            previews.removeAll()
            levels.removeAll()
        } else {
            lastActivity = .now   // the silence clock doesn't count the pause
        }
        Log.recording.info("Recording \(self.isPaused ? "paused" : "resumed", privacy: .public)")
    }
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

    private func snapshot(entries ids: [TranscriptEntry.ID], speakers keys: [SpeakerKey]) -> EditSnapshot {
        var entries: [TranscriptEntry.ID: (index: Int, entry: TranscriptEntry)?] = [:]
        for id in ids {
            // updateValue keeps a nil ("did not exist"); assigning nil would drop the key.
            entries.updateValue(session.entries.firstIndex { $0.id == id }.map { ($0, session.entries[$0]) }, forKey: id)
        }
        var speakers: [SpeakerKey: Speaker?] = [:]
        for key in keys { speakers.updateValue(session.speakers[key], forKey: key) }
        return EditSnapshot(sessionID: session.id, entries: entries, speakers: speakers)
    }

    private func restore(_ snapshot: EditSnapshot) {
        for (id, saved) in snapshot.entries.sorted(by: { ($0.value?.index ?? 0) < ($1.value?.index ?? 0) }) {
            let current = session.entries.firstIndex { $0.id == id }
            switch (saved, current) {
            case (let saved?, let index?): session.entries[index] = saved.entry
            case (let saved?, nil): session.entries.insert(saved.entry, at: min(saved.index, session.entries.count))
            case (nil, let index?): session.entries.remove(at: index)
            case (nil, nil): break
            }
        }
        for (key, speaker) in snapshot.speakers { session.speakers[key] = speaker }
    }

    /// Makes a change undoable by remembering the paragraphs and speakers it may touch.
    private func performEdit(_ name: String, entries ids: [TranscriptEntry.ID], speakers keys: [SpeakerKey] = [],
                             _ change: () -> Void) {
        let before = snapshot(entries: ids, speakers: keys)
        let existing = Set(session.entries.map(\.id))
        change()
        // Paragraphs the change created (such as by splitting) did not exist before, so undo removes them.
        var entries = before.entries
        for entry in session.entries where !existing.contains(entry.id) {
            entries.updateValue(nil, forKey: entry.id)
        }
        scheduleSave()
        translatePending()
        registerUndo(EditSnapshot(sessionID: before.sessionID, entries: entries, speakers: before.speakers), name: name)
    }

    private func registerUndo(_ snapshot: EditSnapshot, name: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            guard store.session.id == snapshot.sessionID else { return }
            let redo = store.snapshot(entries: Array(snapshot.entries.keys), speakers: Array(snapshot.speakers.keys))
            store.restore(snapshot)
            store.scheduleSave()
            store.translatePending()
            store.registerUndo(redo, name: name)
        }
        undoManager.setActionName(name)
    }

    func updateText(of id: TranscriptEntry.ID, to text: String) {
        performEdit(String(localized: "Edit Text"), entries: [id]) { session.updateText(of: id, to: text) }
    }

    func assign(_ id: TranscriptEntry.ID, to speaker: SpeakerKey) {
        performEdit(String(localized: "Change Speaker"), entries: [id]) { session.assign(id, to: speaker) }
    }

    func assignToNewSpeaker(_ id: TranscriptEntry.ID) {
        guard let entry = session.entries.first(where: { $0.id == id }) else { return }
        let before = snapshot(entries: [id], speakers: [])
        let key = session.addSpeaker(like: entry.speaker)
        session.assign(id, to: key)
        scheduleSave()
        // The new speaker did not exist before, so undo removes it too.
        registerUndo(EditSnapshot(sessionID: before.sessionID, entries: before.entries, speakers: [key: Speaker?.none]),
                     name: String(localized: "New Speaker"))
    }

    func merge(_ source: SpeakerKey, into target: SpeakerKey) {
        let affected = session.entries.filter { $0.speaker == source }.map(\.id)
        performEdit(String(localized: "Merge Speakers"), entries: affected, speakers: [source, target]) {
            session.merge(source, into: target)
        }
    }

    func toggleHighlight(_ id: TranscriptEntry.ID) {
        performEdit(String(localized: "Highlight"), entries: [id]) { session.toggleHighlight(id) }
    }

    /// Marks the latest paragraph as important (⌃⌥H while recording).
    func highlightLatest() {
        if session.highlightLatest() { scheduleSave() }
    }

    /// Applies the vocabulary corrections to paragraphs already in the open transcript; returns how many changed.
    @discardableResult
    func applyWordReplacementsToTranscript() -> Int {
        let changes = session.entries.compactMap { entry -> (TranscriptEntry.ID, String)? in
            let fixed = WordReplacements.apply(wordReplacements, to: entry.text)
            return fixed == entry.text ? nil : (entry.id, fixed)
        }
        guard !changes.isEmpty else { return 0 }
        performEdit(String(localized: "Apply Custom Words"), entries: changes.map(\.0)) {
            for (id, text) in changes { session.updateText(of: id, to: text) }
        }
        return changes.count
    }

    /// Replaces the open transcript's notes.
    func updateNotes(_ notes: String) {
        guard notes != (session.notes ?? "") else { return }
        session.notes = notes.isEmpty ? nil : notes
        scheduleSave()
    }

    /// Joins a paragraph onto the one before it.
    func mergeWithPrevious(_ id: TranscriptEntry.ID) {
        guard let index = session.entries.firstIndex(where: { $0.id == id }), index > 0 else { return }
        performEdit(String(localized: "Merge Paragraphs"), entries: [session.entries[index - 1].id, id]) {
            session.mergeWithPrevious(id)
        }
    }

    func deleteEntry(_ id: TranscriptEntry.ID) {
        performEdit(String(localized: "Delete Paragraph"), entries: [id]) { session.deleteEntry(id) }
    }

    /// Renames a transcript; an empty name goes back to the date.
    func renameSession(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if id == session.id {
            session.name = trimmed.isEmpty ? nil : trimmed
            saveNow()
        } else if var saved = library.sessions.first(where: { $0.id == id }) {
            saved.name = trimmed.isEmpty ? nil : trimmed
            library.save(saved)
        }
    }

    /// Stars or unstars a transcript, keeping it at the top of the list.
    func toggleStar(_ id: UUID) {
        if id == session.id {
            session.isStarred = session.isStarred == true ? nil : true
            saveNow()
        } else if var saved = library.sessions.first(where: { $0.id == id }) {
            saved.isStarred = saved.isStarred == true ? nil : true
            library.save(saved)
        }
    }

    func rename(_ key: SpeakerKey, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let previous = session.speakers[key]?.name
        performEdit(String(localized: "Rename Speaker"), entries: [], speakers: [key]) {
            session.speakers[key]?.name = trimmed.isEmpty ? nil : trimmed
        }
        guard !trimmed.isEmpty, trimmed != previous else { return }
        // A corrected name keeps the voice learned under the old one instead of adding a near-copy.
        if let previous { voiceLibrary.rename(previous, to: trimmed) }
        Task { await rememberVoice(of: key, as: trimmed) }
    }

    // MARK: - Transcripts

    func newSession() {
        guard isIdle else { return }
        saveNow()
        session = TranscriptSession()
        previews.removeAll()
        summaryError = nil
    }

    func open(_ id: UUID) {
        guard isIdle, id != session.id, let saved = library.sessions.first(where: { $0.id == id }) else { return }
        saveNow()
        session = saved
        previews.removeAll()
        summaryError = nil
        translatePending()
    }

    func delete(_ id: UUID) {
        guard isIdle else { return }
        if id == session.id {
            pendingSave?.cancel()
            session = TranscriptSession()
        }
        library.delete(id)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    /// Saves now instead of after the usual short delay, e.g. before the app quits.
    func flush() {
        saveNow()
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        library.save(session)
    }

    func start() async {
        guard !isRunning, !isBusy, captureMicrophone || captureSystemAudio else { return }

        do {
            let choice = languageChoice
            let previewLanguage = language
            status = .preparing(String(localized: "Loading Apple speech model for \(previewLanguage.displayName)…"))
            _ = try await LiveTranscriber.prepare(localeID: previewLanguage.appleLocaleID)

            let recognizer: any SpeechRecognizing
            if let choice {
                status = .preparing(String(localized: "Loading \(choice.displayName) models (the first run downloads about \(choice.modelSize))…"))
                recognizer = try await ModelLibrary.shared.recognizer(for: choice, progress: modelProgress(choice.modelName))
            } else {
                status = .preparing(String(localized: "Loading language detection (the first run downloads about \(SenseVoiceRecognizer.modelSize))…"))
                recognizer = AutomaticRecognizer(senseVoice: try await ModelLibrary.shared.senseVoiceManager(
                                                     progress: modelProgress(TranscriptionLanguage.chinese.modelName)),
                                                 initialLanguage: previewLanguage)
                detectedLanguage = previewLanguage
            }

            if captureMicrophone {
                status = .preparing(String(localized: "Waiting for microphone access…"))
                guard await MicrophoneCapture.requestPermission() else { throw MicrophoneError.permissionDenied }
            }

            status = .preparing(String(localized: "Starting…"))
            let sources = AudioSource.allCases.filter { $0 == .microphone ? captureMicrophone : captureSystemAudio }
            microphoneMeSlot = nil
            let nextRun = session.runs + 1
            var recordings: [Recording] = []
            for source in sources {
                let enrollment = source == .microphone ? voiceProfile?.samples : nil
                let models = try await ModelLibrary.shared.sortformerModels(progress: modelProgress(SpeakerTracker.modelName))
                let tracker = SpeakerTracker(models: models, enrollment: enrollment)
                if source == .microphone { microphoneMeSlot = tracker.enrolledSlot }
                var recorder: AudioFileRecorder?
                if saveAudio {
                    let fileName = "run\(nextRun)-\(source.rawValue).m4a"
                    recorder = try? AudioFileRecorder(url: library.audioDirectory(for: session.id).appending(path: fileName))
                    if recorder != nil {
                        recordings.append(Recording(run: nextRun, source: source, fileName: fileName, startedAt: .now))
                    }
                }
                let pipeline = SourcePipeline(previewLanguage: previewLanguage, automatic: choice == nil,
                                              recognizer: recognizer, tracker: tracker, recorder: recorder) { [weak self] event in
                    MainActor.assumeIsolated { self?.handle(event, from: source) }
                }
                try await pipeline.start()
                pipelines[source] = pipeline
            }

            session.runs += 1
            run = session.runs
            pipelineStart = .now
            // The files start with the first captured buffer, which is about now.
            session.recordings = (session.recordings ?? []) + recordings.map {
                Recording(run: $0.run, source: $0.source, fileName: $0.fileName, startedAt: pipelineStart)
            }
            startSpeechOutput()
            if let pipeline = pipelines[.microphone] {
                let capture = MicrophoneCapture()
                microphone = capture
                let output = speechOutput
                try capture.start(device: { [weak self] in
                    AudioInputDevices.current(preferredUID: self?.microphoneUID)?.id
                }) { [pauseFlag] buffer in
                    guard !pauseFlag.isOn else { return }
                    pipeline.append(buffer)
                    output?.passThrough(buffer)
                }
            }
            systemAudioActive = pipelines[.system] != nil
            if let pipeline = pipelines[.system] {
                let capture = SystemAudioCapture()
                systemAudio = capture
                try capture.start(app: systemAudioApp) { [pauseFlag] buffer in
                    guard !pauseFlag.isOn else { return }
                    pipeline.append(buffer)
                }
            }

            if session.startedAt == nil {
                session.startedAt = pipelineStart
                nameAfterCalendarMeeting()
            }
            status = .running
            lastActivity = .now
            stoppedForSilence = false
            watchLevels()
            // Speaker keys repeat across transcripts (each starts at run 1), so attempts start over.
            liveRecognitionAttempts.removeAll()
            watchForSilence()
            Log.recording.info("Started run \(self.run, privacy: .public): sources \(sources.map(\.rawValue), privacy: .public), language \(choice?.rawValue ?? "automatic", privacy: .public), voice profile \(self.voiceProfile != nil), me slot \(self.microphoneMeSlot ?? -1)")
        } catch {
            Log.recording.error("Could not start: \(error.localizedDescription, privacy: .public)")
            await teardown()
            status = .failed(error.localizedDescription)
        }
    }

    /// Start if idle, stop if recording; ignored while starting or finishing.
    func toggleRecording() async {
        if isRunning {
            await stop()
        } else if isIdle {
            await start()
        }
    }

    func stop() async {
        guard isRunning else { return }
        status = .preparing(String(localized: "Finishing…"))
        await teardown()
        saveNow()
        status = .idle
        polishPending()
        Task {
            await recognizeKnownVoices()
            summarizeIfWanted()
        }
        Log.recording.info("Stopped run \(self.run, privacy: .public); transcript has \(self.session.entries.count) paragraphs")
    }

    private func teardown() async {
        defer { stopSpeechOutput() }
        silenceWatch?.cancel()
        silenceWatch = nil
        isPaused = false
        pauseFlag.isOn = false
        levelWatch?.cancel()
        levelWatch = nil
        levels.removeAll()
        elapsedSeconds = 0
        microphone?.stop()
        systemAudio?.stop()
        microphone = nil
        systemAudio = nil
        for pipeline in pipelines.values {
            await pipeline.finish()
        }
        pipelines.removeAll()

        // Let events already queued on the main thread land before clearing the previews.
        await Task.yield()
        flushHeldMicrophonePieces(all: true)
        systemAudioActive = false
        previews.removeAll()
    }

    func handle(_ event: SourcePipeline.Event, from source: AudioSource) {
        switch event {
        case .preview(let text):
            previews[source] = WordReplacements.apply(wordReplacements, to: text)
            if !text.isEmpty { lastActivity = .now }
        case .languageDetected(let detected):
            detectedLanguage = detected
        case .committed(let pieces) where source == .microphone && isFilteringEcho:
            lastActivity = .now
            let now = Date.now
            heldMicrophonePieces += pieces.map { ($0, now) }
            scheduleEchoFlush()
        case .committed(let pieces):
            if !pieces.isEmpty { lastActivity = .now }
            for piece in pieces {
                add(piece, from: source)
            }
            if !pieces.isEmpty {
                scheduleSave()
                translatePending()
            }
        }
    }

    // MARK: - Speaker echo

    private func scheduleEchoFlush() {
        guard echoFlush == nil else { return }
        echoFlush = Task {
            try? await Task.sleep(for: .seconds(echoHoldSeconds))
            echoFlush = nil
            flushHeldMicrophonePieces(all: false)
            if !heldMicrophonePieces.isEmpty { scheduleEchoFlush() }
        }
    }

    /// Adds held microphone pieces that have waited long enough, dropping those that system audio also heard.
    func flushHeldMicrophonePieces(all: Bool) {
        let cutoff = Date.now.addingTimeInterval(-echoHoldSeconds)
        var added = false
        heldMicrophonePieces.removeAll { held in
            guard all || held.time <= cutoff else { return false }
            let time = pipelineStart.addingTimeInterval(held.piece.start)
            let system = recentSystemText(around: time) + " " + (previews[.system] ?? "")
            if !EchoFilter.isEcho(held.piece.text, of: system) {
                add(held.piece, from: .microphone)
                added = true
            }
            return true
        }
        if added {
            scheduleSave()
            translatePending()
        }
    }

    /// What system audio said within `EchoFilter.window` of a moment.
    private func recentSystemText(around time: Date) -> String {
        session.entries
            .filter { $0.speaker.source == .system && $0.lastUpdate >= time.addingTimeInterval(-EchoFilter.window)
                && $0.startedAt <= time.addingTimeInterval(EchoFilter.window) }
            .map(\.text)
            .joined(separator: " ")
    }

    // MARK: - Summary

    /// Summarizes the open transcript in Chinese and saves the summary with it.
    /// Transcripts shorter than this many characters are not summarized automatically.
    static let minimumCharactersToSummarize = 200

    /// Summarizes the open transcript in the background after recording or importing, when that is
    /// turned on, the transcript is long enough, and its summary is missing or out of date. Waits for
    /// translations first so the summary can use them. Failures (such as Apple Intelligence being off)
    /// stay quiet: the user didn't ask for this summary.
    @discardableResult
    func summarizeIfWanted() -> Task<Void, Never>? {
        guard summarizeWhenDone, !isSummarizing, session.summary == nil || session.summaryIsOutdated,
              session.entries.reduce(0, { $0 + $1.text.count }) >= Self.minimumCharactersToSummarize
        else { return nil }
        let sessionID = session.id
        return Task {
            for _ in 0..<200 where !translating.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard session.id == sessionID, isIdle else { return }
            await summarize(quietly: true)
        }
    }

    /// Set when the style changes while a summary is being written, so it is written again afterwards.
    @ObservationIgnored private var resummarizeWhenDone = false

    /// Chooses a summary style from the Summarize menu and rewrites the summary in it.
    func chooseSummaryStyle(_ style: SummaryStyle) async {
        summaryStyle = style
        if isSummarizing {
            resummarizeWhenDone = true
        } else if !session.entries.isEmpty {
            await summarize()
        }
    }

    func summarize(quietly: Bool = false) async {
        guard !isSummarizing, !session.entries.isEmpty else { return }
        defer {
            if resummarizeWhenDone {
                resummarizeWhenDone = false
                Task { await summarize() }
            }
        }
        let sessionID = session.id
        let lines = SummaryInput.lines(for: session)
        let entryCount = session.entries.count
        summaryError = nil
        summaryProgress = "…"
        defer { summaryProgress = nil }
        do {
            let draft = try await activeSummarizer.summarize(lines: lines, in: translationTarget, style: summaryStyle) { done, total in
                Task { @MainActor [weak self] in
                    if self?.isSummarizing == true { self?.summaryProgress = "\(done + 1)/\(total)" }
                }
            }
            guard session.id == sessionID else { return }
            session.summary = TranscriptSummary.make(from: draft, source: lines.joined(separator: "\n"),
                                                     entryCount: entryCount)
            saveNow()
            summaryProgress = String(localized: "chapters")
            await addChapters(sessionID: sessionID)
        } catch {
            if quietly {
                Log.recording.info("Automatic summary skipped: \(error.localizedDescription, privacy: .public)")
            } else {
                summaryError = error.localizedDescription
            }
        }
    }

    // MARK: - Translation

    /// Translates every paragraph whose current text has no translation yet. Paragraphs that grow while
    /// being translated are picked up again when that translation finishes.
    func translatePending() {
        guard showTranslation else { return }
        let target = translationTarget
        for entry in session.entries where entry.needsTranslation(into: target) && !translating.contains(entry.id) {
            translating.insert(entry.id)
            let (id, source, language, sessionID) = (entry.id, entry.textToTranslate, entry.language, session.id)
            Task {
                do {
                    let translation = try await translator.translate(source, from: language, to: target)
                    // Clear the mark before looking again, or a paragraph that changed meanwhile is skipped.
                    translating.remove(id)
                    guard session.id == sessionID, target == translationTarget else { translatePending(); return }
                    if session.applyTranslation(translation, of: source, to: id, in: target) { scheduleSave() }
                    translatePending()
                    polishPending()
                } catch {
                    translating.remove(id)
                    Log.translation.error("Translation failed: \(error.localizedDescription, privacy: .public)")
                    translationError = error.localizedDescription
                }
            }
        }
    }

    /// Paragraphs per Claude request, and earlier paragraphs sent along as context.
    static let polishBatch = 8
    static let polishContext = 6

    /// Sends finished paragraphs whose translation hasn't been polished to Claude, a few at a time with
    /// the paragraphs before them as context. A paragraph is finished once another follows it, or when
    /// not recording. Results are dropped if the paragraph changed meanwhile.
    func polishPending() {
        // One request at a time: the command-line backends take seconds each, and the next batch is sent
        // as soon as this one finishes.
        guard polishWithClaude, showTranslation, polishing.isEmpty, Date.now >= polishPausedUntil,
              let polisher = makePolisher() else { return }
        let target = translationTarget
        let lastIndex = session.entries.indices.last
        let ready = session.entries.indices.filter { index in
            let entry = session.entries[index]
            return (index != lastIndex || !isRunning) && entry.translationPolished != true
                && !polishing.contains(entry.id) && entry.translation(in: target) != nil
                && entry.translationSource == entry.textToTranslate && entry.language != target
        }
        guard let first = ready.first else { return }
        let batch = Array(ready.prefix(Self.polishBatch))
        let item = { (index: Int) -> PolishItem in
            let entry = self.session.entries[index]
            return PolishItem(id: index, speaker: self.session.speaker(for: entry.speaker).displayName,
                              original: entry.textToTranslate, draft: entry.translation ?? "")
        }
        let items = batch.map(item)
        let context = (max(0, first - Self.polishContext)..<first).map(item)
        let sent = Dictionary(uniqueKeysWithValues: batch.map { (session.entries[$0].id, session.entries[$0].textToTranslate) })
        let ids = Dictionary(uniqueKeysWithValues: batch.map { ($0, session.entries[$0].id) })
        polishing.formUnion(sent.keys)
        let sessionID = session.id
        Task {
            defer { polishing.subtract(sent.keys) }
            do {
                let polished = try await polisher.polish(items, context: context, into: target)
                // An answer with nothing usable (cut off, or not JSON) is a failure, not "nothing to improve".
                guard !polished.isEmpty else { throw ClaudeClient.APIError(status: 200, message: String(localized: "unreadable answer")) }
                guard session.id == sessionID, target == translationTarget else { return }
                for (position, text) in polished {
                    guard let id = ids[position], let index = session.entries.firstIndex(where: { $0.id == id }),
                          session.entries[index].textToTranslate == sent[id] else { continue }
                    session.entries[index].translation = text
                    session.entries[index].translationPolished = true
                }
                // Paragraphs Claude skipped count as done, so they aren't sent again and again.
                for id in sent.keys {
                    if let index = session.entries.firstIndex(where: { $0.id == id }),
                       session.entries[index].textToTranslate == sent[id] {
                        session.entries[index].translationPolished = true
                    }
                }
                scheduleSave()
                polishing.subtract(sent.keys)   // before asking for the next batch, which waits for this one
                polishPending()
            } catch {
                Log.translation.error("Polishing failed: \(error.localizedDescription, privacy: .public)")
                polishPausedUntil = .now.addingTimeInterval(60)
                translationError = error.localizedDescription
            }
        }
    }

    /// Translates the live text of each source. While one translation is running, newer text waits and is
    /// translated as soon as it finishes, so requests never pile up behind fast-changing previews.
    func translatePreviews() {
        for source in AudioSource.allCases {
            let text = TextCleaner.clean(previews[source] ?? "", language: language)
            guard showTranslation, language != translationTarget, !text.isEmpty else {
                if previewTranslations[source] != nil { previewTranslations[source] = nil }
                continue
            }
            guard !previewsTranslating.contains(source) else { continue }
            previewsTranslating.insert(source)
            let (language, target) = (language, translationTarget)
            Task {
                let translation = try? await translator.translate(text, from: language, to: target)
                previewsTranslating.remove(source)
                let current = TextCleaner.clean(previews[source] ?? "", language: language)
                if let translation, showTranslation, target == translationTarget, !current.isEmpty {
                    previewTranslations[source] = translation
                }
                if current != text { translatePreviews() }
            }
        }
    }

    private func add(_ raw: SourcePipeline.Piece, from source: AudioSource) {
        let piece = SourcePipeline.Piece(speaker: raw.speaker, text: WordReplacements.apply(wordReplacements, to: raw.text),
                                         start: raw.start, language: raw.language)
        let language = piece.language
        guard !piece.text.isEmpty else { return }
        let key = SpeakerKey(run: run, source: source, slot: piece.speaker)
        if session.speakers[key] == nil {
            let isMe = source == .microphone && piece.speaker == microphoneMeSlot && voiceProfile != nil
            session.speakers[key] = Speaker(number: session.speakers.count + 1,
                                            name: isMe ? voiceProfile?.name : nil, isMe: isMe ? true : nil)
        }

        let time = pipelineStart.addingTimeInterval(piece.start)
        if let last = session.entries.indices.last, session.entries[last].speaker == key,
           session.entries[last].language == language,
           time.timeIntervalSince(session.entries[last].lastUpdate) < Self.paragraphGap,
           session.entries[last].text.count < Self.maxParagraphCharacters,
           time.timeIntervalSince(session.entries[last].startedAt) < Self.maxParagraphDuration {
            let separator = language.usesWordSpacing ? " " : ""
            session.entries[last].text += separator + SentenceAligner.continuing(session.entries[last].text, with: piece.text)
            session.entries[last].lastUpdate = max(time, session.entries[last].lastUpdate)
        } else {
            session.entries.append(TranscriptEntry(speaker: key, startedAt: time, text: piece.text, lastUpdate: time,
                                                   spokenLanguage: language))
        }
        if source == .microphone, let entry = session.entries.last { speakTranslation(of: piece, in: entry.id) }
        recognizeWhileRecording(key)
    }

    // MARK: - Spoken translation

    private func startSpeechOutput() {
        speechError = nil
        guard speakTranslation else { return }
        guard let device = AudioOutputDevices.current(preferredUID: speechOutputUID) else {
            speechError = SpeechOutputError.noMeetingDevice.localizedDescription
            Log.audio.error("Spoken translation: no virtual output device")
            return
        }
        do {
            let output = try SpeechOutput(deviceID: device.id, originalVolume: sendOriginalVoice ? Self.originalVoiceVolume : 0)
            if let speechVoiceID { output.voiceIdentifiers[spokenLanguage] = speechVoiceID }
            speechOutput = output
            speaker = output
            Log.audio.info("Spoken translation into \(device.name, privacy: .public)")
        } catch {
            speechError = error.localizedDescription
        }
    }

    private func stopSpeechOutput() {
        speechOutput?.stop()
        speechOutput = nil
        speaker = nil
    }

    /// Translates the user's own words into `spokenLanguage` and says them. With a voice profile, only the
    /// recognized user is spoken; without one, everything the microphone hears.
    private func speakTranslation(of piece: SourcePipeline.Piece, in entryID: TranscriptEntry.ID) {
        guard speakTranslation, let speaker, piece.language != spokenLanguage else { return }
        if voiceProfile != nil, piece.speaker != microphoneMeSlot { return }
        let (text, source, target, previous) = (piece.text, piece.language, spokenLanguage, speakingChain)
        speakingChain = Task {
            let translation = try? await translator.translate(text, from: source, to: target)
            await previous?.value
            guard let translation, !translation.isEmpty else { return }
            speaker.speak(translation, in: target)
            if let index = session.entries.firstIndex(where: { $0.id == entryID }) {
                let existing = session.entries[index].spokenTranslation
                session.entries[index].spokenTranslation = existing.map { $0 + (target.usesWordSpacing ? " " : "") + translation }
                    ?? translation
                scheduleSave()
            }
        }
    }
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
