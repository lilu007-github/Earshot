import Foundation

/// Subtitle files written next to a video, named so players such as IINA and VLC pick them up.
enum SubtitleFiles {
    struct Written: Equatable {
        /// The subtitles alone, in the subtitle language.
        let translated: URL
        /// The original with the subtitles under it; nil when the video is already in the subtitle language.
        let bilingual: URL?
        /// A copy of the video with the subtitles drawn in (`SubtitledVideo`), when asked for and made.
        var video: URL? = nil

        var all: [URL] { [translated] + [bilingual, video].compactMap { $0 } }
    }

    /// "Movie.zh.srt" (the subtitles) and "Movie.ja-zh.srt" (original and subtitles) beside "Movie.mp4", named by
    /// the video's language and the subtitle language.
    static func urls(for video: URL, from source: TranscriptionLanguage, to target: TranscriptionLanguage,
                     in folder: URL? = nil) -> Written {
        let base = video.deletingPathExtension().lastPathComponent
        let folder = folder ?? video.deletingLastPathComponent()
        return Written(translated: folder.appending(path: "\(base).\(target.fileCode).srt"),
                       bilingual: source == target ? nil : folder.appending(path: "\(base).\(source.fileCode)-\(target.fileCode).srt"))
    }

    /// The language most of the transcript is in (by amount of text).
    static func mainLanguage(of session: TranscriptSession) -> TranscriptionLanguage? {
        let amounts = session.entries.reduce(into: [TranscriptionLanguage: Int]()) { $0[$1.language, default: 0] += $1.text.count }
        return amounts.max { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }?.key
    }

    /// Writes the files next to the video, or into `fallback` (Downloads) if the video's folder can't be written.
    static func write(_ session: TranscriptSession, to target: TranscriptionLanguage, for video: URL, fallback: URL) throws -> Written {
        let source = mainLanguage(of: session) ?? target
        let translated = TranscriptExporter.srt(session, text: .chinese, clean: true, target: target)
        let bilingual = TranscriptExporter.srt(session, text: .bilingual, clean: true, target: target)
        func write(_ files: Written) throws {
            try translated.write(to: files.translated, atomically: true, encoding: .utf8)
            try files.bilingual.map { try bilingual.write(to: $0, atomically: true, encoding: .utf8) }
        }
        do {
            let files = urls(for: video, from: source, to: target)
            try write(files)
            return files
        } catch {
            let files = urls(for: video, from: source, to: target, in: fallback)
            try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
            try write(files)
            return files
        }
    }
}
