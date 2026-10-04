import SwiftUI

/// The user's own notes for the open transcript, typed while listening.
struct NotesView: View {
    let store: TranscriptStore
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $draft)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(10)
            .focused($focused)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Write your own notes here. They are saved with the transcript, exported with it, and used by summaries and questions.")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                draft = store.session.notes ?? ""
                focused = true
            }
            .onChange(of: draft) { store.updateNotes(draft) }
            .onChange(of: store.session.id) { draft = store.session.notes ?? "" }
    }
}
