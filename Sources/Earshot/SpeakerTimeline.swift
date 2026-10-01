import SwiftUI

/// Who spoke when, as coloured stretches along the recording.
enum SpeakerTimeline {
    struct Segment: Equatable {
        let speakerNumber: Int
        /// Fractions of the whole recording, 0–1.
        let start: Double
        let end: Double
        /// The first paragraph of the stretch, to jump to.
        let entryID: TranscriptEntry.ID
    }

    /// Each paragraph lasts until the next one starts (at most `maxGap` seconds past its last words);
    /// neighbouring paragraphs by the same speaker join into one stretch.
    static func segments(for session: TranscriptSession, maxGap: Double = 10) -> [Segment] {
        let entries = session.entries.filter { !$0.text.isEmpty }
        guard let origin = session.startedAt ?? entries.first?.startedAt, entries.count >= 2 else { return [] }
        let ends = entries.indices.map { index -> Date in
            let natural = entries[index].lastUpdate.addingTimeInterval(maxGap)
            return index + 1 < entries.count ? min(entries[index + 1].startedAt, natural) : entries[index].lastUpdate.addingTimeInterval(3)
        }
        let total = (ends.max() ?? origin).timeIntervalSince(origin)
        guard total > 0 else { return [] }
        var segments: [Segment] = []
        for (index, entry) in entries.enumerated() {
            let number = session.speaker(for: entry.speaker).number
            let start = max(0, entry.startedAt.timeIntervalSince(origin) / total)
            let end = min(1, ends[index].timeIntervalSince(origin) / total)
            if let last = segments.last, last.speakerNumber == number, start - last.end < 0.005 {
                segments[segments.count - 1] = Segment(speakerNumber: number, start: last.start, end: end, entryID: last.entryID)
            } else if end > start {
                segments.append(Segment(speakerNumber: number, start: start, end: end, entryID: entry.id))
            }
        }
        return segments
    }

    /// The stretch at `fraction` of the way along, or the nearest one before it.
    static func segment(at fraction: Double, in segments: [Segment]) -> Segment? {
        segments.last { $0.start <= fraction } ?? segments.first
    }
}

/// The timeline bar; clicking it scrolls the transcript to that moment.
struct SpeakerTimelineBar: View {
    let segments: [SpeakerTimeline.Segment]
    let onSelect: (TranscriptEntry.ID) -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Speaker(number: segment.speakerNumber).color
                        .frame(width: max(1, geometry.size.width * (segment.end - segment.start)))
                        .offset(x: geometry.size.width * segment.start)
                }
            }
            .clipShape(Capsule())
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let fraction = tap.location.x / max(geometry.size.width, 1)
                if let segment = SpeakerTimeline.segment(at: fraction, in: segments) { onSelect(segment.entryID) }
            })
        }
        .frame(height: 10)
        .help("Who spoke when; click to jump there")
    }
}
