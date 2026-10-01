import Foundation

/// Fetches the audio of a web video (YouTube and the many sites yt-dlp supports) for transcription.
protocol MediaDownloading: Sendable {
    /// Downloads into `folder`; returns the video's title and the audio file. `progress` gets 0–1.
    func download(_ link: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws
        -> (title: String, file: URL)
}

/// yt-dlp, installed by the user (brew install yt-dlp); it uses ffmpeg to extract the audio.
struct YTDLPDownloader: MediaDownloading {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var executable: URL? { CommandLineCompleter.find("yt-dlp") }

    /// A line yt-dlp prints while downloading ("[earshot] 42.5%"), as a fraction.
    static func progress(in line: String) -> Double? {
        guard let range = line.range(of: "[earshot]") else { return nil }
        let number = line[range.upperBound...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
        return Double(number).map { min(max($0 / 100, 0), 1) }
    }

    /// The last "title<TAB>path" line yt-dlp prints once the audio file is ready.
    static func result(in output: String) -> (title: String, path: String)? {
        for line in output.split(whereSeparator: \.isNewline).reversed() {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            if parts.count == 2, parts[1].hasPrefix("/") { return (parts[0], parts[1]) }
        }
        return nil
    }

    func download(_ link: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws
        -> (title: String, file: URL) {
        guard let executable = Self.executable else {
            throw Failure(message: String(localized: "Transcribing links needs yt-dlp. Install it in Terminal with: brew install yt-dlp"))
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--no-playlist", "--format", "bestaudio/best", "--extract-audio", "--audio-format", "m4a",
                             "--output", folder.appending(path: "source.%(ext)s").path(percentEncoded: false),
                             "--newline", "--progress-template", "download:[earshot] %(progress._percent_str)s",
                             "--no-simulate", "--print", "after_move:%(title)s\t%(filepath)s", link.absoluteString]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (CommandLineCompleter.searchDirectories.map { $0.path(percentEncoded: false) }
                               + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")   // finds ffmpeg
        process.environment = environment
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let collected = OutputCollector()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            collected.append(text)
            for line in text.split(whereSeparator: \.isNewline) {
                if let fraction = Self.progress(in: String(line)) { progress(fraction) }
            }
        }
        try process.run()
        let errorReader = Task.detached { stderr.fileHandleForReading.readDataToEndOfFile() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    process.waitUntilExit()
                    continuation.resume()
                }
            }
        } onCancel: {
            process.terminate()
        }
        stdout.fileHandleForReading.readabilityHandler = nil
        collected.append(String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        let errors = String(decoding: await errorReader.value, as: UTF8.self)
        try Task.checkCancellation()

        guard process.terminationStatus == 0, let result = Self.result(in: collected.text) else {
            let detail = errors.split(whereSeparator: \.isNewline).last { $0.contains("ERROR") }.map(String.init)
                ?? String(errors.suffix(300))
            throw Failure(message: String(localized: "Couldn't download the audio: \(detail.trimmingCharacters(in: .whitespacesAndNewlines))"))
        }
        return (result.title, URL(fileURLWithPath: result.path))
    }
}

/// Text gathered from a pipe on another thread.
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""
    var text: String { lock.withLock { buffer } }
    func append(_ more: String) { lock.withLock { buffer += more } }
}
