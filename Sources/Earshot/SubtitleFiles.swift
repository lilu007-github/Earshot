import Foundation

/// Subtitle files written next to a video, named so players such as IINA and VLC pick them up.
enum SubtitleFiles {
    struct Written: Equatable {
        let chinese: URL
        let bilingual: URL
    }

    /// "Movie.zh.srt" (Chinese) and "Movie.ja-zh.srt" (Japanese and Chinese) beside "Movie.mp4".
    static func urls(for video: URL, in folder: URL? = nil) -> Written {
        let base = video.deletingPathExtension().lastPathComponent
        let folder = folder ?? video.deletingLastPathComponent()
        return Written(chinese: folder.appending(path: base + ".zh.srt"), bilingual: folder.appending(path: base + ".ja-zh.srt"))
    }

    /// Writes both files next to the video, or into `fallback` (Downloads) if the video's folder can't be written.
    static func write(_ session: TranscriptSession, for video: URL, fallback: URL) throws -> Written {
        let chinese = TranscriptExporter.srt(session, text: .chinese, clean: true)
        let bilingual = TranscriptExporter.srt(session, text: .bilingual, clean: true)
        do {
            let files = urls(for: video)
            try chinese.write(to: files.chinese, atomically: true, encoding: .utf8)
            try bilingual.write(to: files.bilingual, atomically: true, encoding: .utf8)
            return files
        } catch {
            let files = urls(for: video, in: fallback)
            try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
            try chinese.write(to: files.chinese, atomically: true, encoding: .utf8)
            try bilingual.write(to: files.bilingual, atomically: true, encoding: .utf8)
            return files
        }
    }
}
