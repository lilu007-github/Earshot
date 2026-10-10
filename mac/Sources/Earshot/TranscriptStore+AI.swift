import FluidAudio
import Foundation

/// Summaries, chapters, questions, and the speaking coach (on-device or the AI backend).
extension TranscriptStore {

    // MARK: - Speaking coach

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
        let coach = activeCoach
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

    /// Samples each pipeline's loudness ten times a second for the meters, and keeps the elapsed time.
    func watchLevels() {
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

    /// True when nothing has been heard for `autoStopMinutes`.
    func isSilentTooLong(now: Date = .now) -> Bool {
        autoStopMinutes > 0 && now.timeIntervalSince(lastActivity) >= Double(autoStopMinutes) * 60
    }

    func markStoppedForSilence() { stoppedForSilence = true }

    func watchForSilence() {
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

    /// Applies `keepRecordingsDays`, sparing the open transcript.
    func deleteOldRecordings(now: Date = .now) {
        guard keepRecordingsDays > 0 else { return }
        library.deleteRecordings(recordedBefore: now.addingTimeInterval(-Double(keepRecordingsDays) * 86_400), except: session.id)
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
        let history = session.chat ?? []
        let message = ChatMessage(question: question, answer: "")
        session.chat = history + [message]
        isAnswering = true
        defer { isAnswering = false }
        let answer: String
        do {
            answer = try await activeAnswerer.answer(question, lines: lines ?? TranscriptContext.lines(for: session), history: history)
        } catch {
            answer = "⚠️ " + error.localizedDescription
        }
        guard session.id == sessionID, let index = session.chat?.firstIndex(where: { $0.id == message.id }) else { return }
        session.chat?[index].answer = answer
        saveNow()
    }

    /// Removes one question and its answer.
    func deleteChatMessage(_ id: ChatMessage.ID) {
        guard !isAnswering else { return }
        session.chat?.removeAll { $0.id == id }
        if session.chat?.isEmpty == true { session.chat = nil }
        scheduleSave()
    }

    /// Asks a question again, replacing its answer (after switching to a better model, say).
    func askAgain(_ id: ChatMessage.ID) async {
        guard !isAnswering, let index = session.chat?.firstIndex(where: { $0.id == id }), let question = session.chat?[index].question
        else { return }
        session.chat?.removeSubrange(index...)
        if session.chat?.isEmpty == true { session.chat = nil }
        await ask(question)
    }

    // MARK: - Choosing the AI

    /// Whether `backend` can answer now: a key entered, or the command-line tool installed.
    func isAIBackendReady(_ backend: AIBackend) -> Bool {
        switch backend {
        case .apiKey: claudeAPIKey?.isEmpty == false
        case .claudeCode, .codex: findTool(backend) != nil
        }
    }

    /// The AI chat's model menu: nil is Apple's on-device model. The same setting as "Summaries and Questions",
    /// so summaries, the coach and Ask All Transcripts follow it too.
    func chooseAI(_ backend: AIBackend?) {
        guard let backend else { useClaudeForAI = false; return }
        aiBackend = backend
        useClaudeForAI = true
    }

    func clearChat() {
        session.chat = nil
        scheduleSave()
    }

    // MARK: - Asking across all transcripts

    /// Every transcript, with the open one as it is now.
    var allSessions: [TranscriptSession] {
        var sessions = library.sessions.map { $0.id == session.id ? session : $0 }
        if !sessions.contains(where: { $0.id == session.id }) { sessions.append(session) }
        return sessions
    }

    /// Answers a question from the most relevant parts of every transcript, with the AI backend if one is set
    /// up (it can read far more) or the on-device model; the answer lists the transcripts it drew on.
    func askLibrary(_ question: String) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAskingLibrary else { return }
        let answerer = activeLibraryAnswerer
        let context = LibraryContext.build(for: question, sessions: allSessions, budget: answerer.budget)
        var message = LibraryChatMessage(question: question, answer: "", sources: context.sources)
        libraryChat.append(message)
        isAskingLibrary = true
        defer { isAskingLibrary = false }
        if context.text.isEmpty {
            message.answer = String(localized: "There are no transcripts to search yet.")
        } else {
            do {
                message.answer = try await answerer.answer(question, context: context.text)
            } catch {
                message.answer = "⚠️ " + error.localizedDescription
            }
        }
        if let index = libraryChat.firstIndex(where: { $0.id == message.id }) { libraryChat[index] = message }
        LibraryChatStore(libraryDirectory: library.directory).save(libraryChat)
    }

    func clearLibraryChat() {
        libraryChat = []
        LibraryChatStore(libraryDirectory: library.directory).save([])
    }

    // MARK: - Summary

    /// Summarizes the open transcript in the background after recording or importing, when that is
    /// turned on, the transcript is long enough, and its summary is missing or out of date. Waits for
    /// translations first so the summary can use them. Failures (such as Apple Intelligence being off)
    /// stay quiet: the user didn't ask for this summary.
    @discardableResult
    func summarizeIfWanted() -> Task<Void, Never>? {
        // Without Apple Intelligence (and no Claude or ChatGPT) don't even try; Settings says why.
        guard summarizeWhenDone, summaryUnavailable == nil, !isSummarizing, session.summary == nil || session.summaryIsOutdated,
              session.entries.reduce(0, { $0 + $1.text.count }) >= Self.minimumCharactersToSummarize
        else { return nil }
        let sessionID = session.id
        return Task {
            for _ in 0..<200 where !translating.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard session.id == sessionID, isIdle else { return }
            await summarize(quietly: true)
        }
    }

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
}
