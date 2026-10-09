import SwiftUI

/// The Coach panel: feedback on one speaker's grammar, phrasing, and pronunciation.
struct CoachView: View {
    let store: TranscriptStore
    @State private var speaker: SpeakerKey?

    private var feedback: SpeakingFeedback? { store.session.coaching }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Feedback on how one person spoke: grammar, more natural phrases, and words that were probably misheard because of pronunciation.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Speaker", selection: $speaker) {
                    ForEach(store.session.orderedSpeakers, id: \.key) { key, other in
                        Text(other.displayName).tag(SpeakerKey?.some(key))
                    }
                }
                HStack {
                    Button("Review Speaking", systemImage: "graduationcap") {
                        if let speaker { Task { await store.coach(speaker) } }
                    }
                    .disabled(speaker == nil || store.isCoaching)
                    if store.isCoaching { ProgressView().controlSize(.small) }
                }
                AIPlaceNote(place: store.aiPlace)
                if let error = store.coachingError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                if let feedback { FeedbackView(feedback: feedback) }
            }
            .padding(14)
        }
        .onAppear { if speaker == nil { speaker = store.defaultCoachedSpeaker } }
        .onChange(of: store.session.id) { speaker = store.defaultCoachedSpeaker }
    }
}

private struct FeedbackView: View {
    let feedback: SpeakingFeedback

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            Text(feedback.speakerName).font(.headline)
            if !feedback.overview.isEmpty {
                Text(feedback.overview).textSelection(.enabled)
            }
            if !feedback.corrections.isEmpty {
                section("Corrections")
                ForEach(Array(feedback.corrections.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.original).strikethrough().foregroundStyle(.secondary)
                        Text(item.better).fontWeight(.medium)
                        if !item.explanation.isEmpty { Text(item.explanation).font(.callout).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                }
            }
            if !feedback.phrases.isEmpty {
                section("More Natural Phrases")
                ForEach(Array(feedback.phrases.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(item.phrase).fontWeight(.medium)
                            Button("Read Aloud", systemImage: "speaker.wave.2") {
                                ReadAloud.shared.speak(item.phrase, language: feedback.spokenLanguage ?? .english)
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        if !item.meaning.isEmpty { Text(item.meaning).font(.callout).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                }
            }
            if !feedback.pronunciation.isEmpty {
                section("Pronunciation")
                ForEach(Array(feedback.pronunciation.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.heard).foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                            Text(item.meant).fontWeight(.medium)
                            Button("Read Aloud", systemImage: "speaker.wave.2") {
                                ReadAloud.shared.speak(item.meant, language: feedback.spokenLanguage ?? .english)
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        if !item.tip.isEmpty { Text(item.tip).font(.callout).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                }
            }
            Text("Reviewed \(feedback.createdAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    private func section(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}
