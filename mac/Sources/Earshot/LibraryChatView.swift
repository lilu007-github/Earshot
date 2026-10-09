import SwiftUI

/// Ask All Transcripts: questions answered from every saved transcript, with links to the sources.
struct LibraryChatView: View {
    let store: TranscriptStore
    @State private var question = ""
    @FocusState private var focused: Bool
    @Environment(\.openWindow) private var openWindow

    /// Suggested questions, as keys into the interface strings.
    private static let suggestions = [
        "What did we decide in recent meetings?",
        "Which conversations talked about the budget?",
        "What did I promise to do?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if store.libraryChat.isEmpty {
                            Text("Ask about everything you have transcribed. Earshot finds the most relevant parts of all your transcripts and answers from them, naming the transcript and time.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Self.suggestions, id: \.self) { key in
                                Button { ask(Bundle.main.localizedString(forKey: key, value: key, table: nil)) } label: {
                                    Text(LocalizedStringKey(key)).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                                .disabled(store.isAskingLibrary)
                            }
                        }
                        ForEach(store.libraryChat) { message in
                            LibraryMessageView(message: message, store: store,
                                               isAnswering: store.isAskingLibrary && message.answer.isEmpty) { id in
                                store.open(id)
                                openWindow(id: EarshotApp.mainWindowID)
                            }
                            .id(message.id)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: store.libraryChat.last?.answer) {
                    if let last = store.libraryChat.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider()
            HStack {
                TextField("Ask about all your transcripts", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .focused($focused)
                    .onSubmit { submit() }
                Button("Ask", systemImage: "arrow.up.circle.fill") { submit() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title2)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || store.isAskingLibrary)
            }
            .padding([.horizontal, .top], 10)
            AIPlaceNote(place: store.aiPlace)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], 10)
        }
        .toolbar {
            if !store.libraryChat.isEmpty {
                Button("Clear Questions", systemImage: "trash") { store.clearLibraryChat() }
                    .disabled(store.isAskingLibrary)
            }
        }
        .navigationTitle("Ask All Transcripts")
        .frame(minWidth: 440, minHeight: 360)
        .onAppear { focused = true }
    }

    private func submit() {
        let text = question
        question = ""
        ask(text)
    }

    private func ask(_ text: String) {
        Task { await store.askLibrary(text) }
    }
}

private struct LibraryMessageView: View {
    let message: LibraryChatMessage
    let store: TranscriptStore
    let isAnswering: Bool
    let onOpen: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                Text(message.answer).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                let sources = message.sources.prefix(6).compactMap { id in store.library.sessions.first { $0.id == id } }
                if !sources.isEmpty {
                    HStack(spacing: 6) {
                        Text("Sources").font(.caption).foregroundStyle(.secondary)
                        ForEach(sources) { session in
                            Button(session.title) { onOpen(session.id) }
                                .buttonStyle(.link)
                                .font(.caption)
                                .lineLimit(1)
                                .disabled(!store.isIdle)
                        }
                    }
                }
            }
        }
    }
}
