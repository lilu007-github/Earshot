import SwiftUI

/// AI Chat about the open transcript: follow-up questions see the chat so far, answers are laid out from Markdown
/// (lists, tables), and the menu at the top picks the model.
struct ChatView: View {
    let store: TranscriptStore
    @State private var question = ""
    @FocusState private var focused: Bool

    private var messages: [ChatMessage] { store.session.chat ?? [] }

    /// Suggested questions, as keys into the interface strings.
    private static let suggestions = [
        "What was this conversation about?",
        "Outline the timeline with dates.",
        "What are the action items?",
        "What did each person want?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                AIChoiceMenu(store: store)
                Spacer()
                if !messages.isEmpty {
                    Button("New Chat", systemImage: "square.and.pencil") { store.clearChat() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Start a new chat about this transcript (clears this one)")
                        .disabled(store.isAnswering)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if messages.isEmpty {
                            Text("Ask anything about this transcript, then follow up. Answers only use what was said.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Self.suggestions, id: \.self) { key in
                                Button { ask(Bundle.main.localizedString(forKey: key, value: key, table: nil)) } label: {
                                    Text(LocalizedStringKey(key)).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .disabled(store.session.entries.isEmpty || store.isAnswering)
                            }
                        }
                        ForEach(messages) { message in
                            MessageView(message: message, isAnswering: store.isAnswering && message.answer.isEmpty,
                                        isLast: message.id == messages.last?.id, store: store)
                                .id(message.id)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: messages.last?.answer) {
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider()
            AllTranscriptsLink()
            Button { Task { await store.catchUp() } } label: {
                Label("What did I miss? (last 5 minutes)", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.borderless)
            .disabled(store.session.entries.isEmpty || store.isAnswering)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            HStack {
                TextField(messages.isEmpty ? "Ask about this transcript" : "Ask a follow-up", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit { submit() }
                Button("Ask", systemImage: "arrow.up.circle.fill") { submit() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title2)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || store.isAnswering
                              || store.session.entries.isEmpty)
            }
            .padding([.horizontal, .top], 10)
            AIPlaceNote(place: store.aiPlace)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], 10)
        }
        .onAppear { focused = true }
    }

    private func submit() {
        let text = question
        question = ""
        ask(text)
    }

    private func ask(_ text: String) {
        Task { await store.ask(text) }
    }
}

/// Which AI answers: Apple's on-device model or one of the user's AI backends. Backends not set up yet open
/// Settings instead.
struct AIChoiceMenu: View {
    let store: TranscriptStore

    private var current: String {
        store.aiClientForAnswers == nil ? String(localized: "Apple Intelligence (this Mac)") : store.aiBackend.title
    }

    var body: some View {
        Menu {
            Button { store.chooseAI(nil) } label: {
                choice("Apple Intelligence (this Mac)", selected: store.aiClientForAnswers == nil)
            }
            Section("Your AI") {
                ForEach(AIBackend.allCases) { backend in
                    if store.isAIBackendReady(backend) {
                        Button { store.chooseAI(backend) } label: {
                            choice(LocalizedStringKey(backend.title), selected: store.aiClientForAnswers != nil && store.aiBackend == backend)
                        }
                    } else {
                        SettingsLink { Text("\(backend.title) (set up in Settings)") }
                    }
                }
            }
            Divider()
            SettingsLink { Text("AI Settings…") }
        } label: {
            Label(current, systemImage: store.aiPlace.icon)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The model that answers. Also used for summaries, the coach and Ask All Transcripts.")
    }

    @ViewBuilder private func choice(_ title: LocalizedStringKey, selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

private struct MessageView: View {
    let message: ChatMessage
    let isAnswering: Bool
    let isLast: Bool
    let store: TranscriptStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.question)
                .fontWeight(.medium)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
            if isAnswering {
                ProgressView().controlSize(.small)
            } else {
                ChatMarkdownView(text: message.answer)
                HStack(spacing: 12) {
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.answer, forType: .string)
                    }
                    if isLast {
                        Button("Ask Again", systemImage: "arrow.clockwise") { Task { await store.askAgain(message.id) } }
                            .help("Ask this again, for example after choosing another model")
                    }
                    Button("Delete", systemImage: "trash") { store.deleteChatMessage(message.id) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(store.isAnswering)
            }
        }
    }
}

/// Opens Ask All Transcripts from the Ask panel.
private struct AllTranscriptsLink: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { openWindow(id: EarshotApp.libraryChatWindowID) } label: {
            Label("Ask All Transcripts…", systemImage: "rectangle.stack.badge.person.crop")
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }
}

/// A line saying where a request will be processed, under the button that sends it.
struct AIPlaceNote: View {
    let place: AIPlace

    var body: some View {
        Label(place.note, systemImage: place.icon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
