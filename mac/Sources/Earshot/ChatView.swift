import SwiftUI

/// Ask questions about the open transcript; answers come from the on-device model.
struct ChatView: View {
    let store: TranscriptStore
    @State private var question = ""
    @FocusState private var focused: Bool

    private var messages: [ChatMessage] { store.session.chat ?? [] }

    /// Suggested questions, as keys into the interface strings.
    private static let suggestions = [
        "What was this conversation about?",
        "What are the action items?",
        "What did each person want?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if messages.isEmpty {
                            Text("Ask anything about this transcript. Answers come from Apple's on-device model and only use what was said.")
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
                            MessageView(message: message, isAnswering: store.isAnswering && message.answer.isEmpty)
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
                TextField("Ask about this transcript", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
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
        .toolbar {
            if !messages.isEmpty {
                Button("Clear Questions", systemImage: "trash") { store.clearChat() }
                    .disabled(store.isAnswering)
            }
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

private struct MessageView: View {
    let message: ChatMessage
    let isAnswering: Bool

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
                Text(message.answer)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
