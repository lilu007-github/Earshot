import AVFoundation
import AppKit
import CoreImage
import Synchronization
import UniformTypeIdentifiers

enum SubtitledVideoError: LocalizedError {
    case noVideo
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noVideo: String(localized: "This file has no picture to put subtitles on.")
        case .failed(let message): String(localized: "Couldn't make the video with subtitles: \(message)")
        }
    }
}

/// A copy of a video with the subtitles drawn into the picture, so they show on a TV whatever the casting method
/// or player (AirPlay from QuickTime or Safari sends no subtitle files). Each frame goes through Core Image
/// (`AVVideoComposition` with a filter handler): the cue at that time is drawn white on a dark box at the
/// bottom centre. Re-encodes the whole video, so it takes minutes for an hour.
enum SubtitledVideo {
    /// "Movie.zh-subtitled.mp4" beside "Movie.mov", named by the subtitle languages like `SubtitleFiles`
    /// ("ja-zh" for bilingual), so a player opening it doesn't also load "Movie.zh.srt" on top.
    static func url(for video: URL, languages code: String, in folder: URL? = nil) -> URL {
        let folder = folder ?? video.deletingLastPathComponent()
        return folder.appending(path: "\(video.deletingPathExtension().lastPathComponent).\(code)-subtitled.mp4")
    }

    /// True for a movie file (by its extension) rather than audio alone.
    static func isVideo(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    /// The cue showing at `time` (seconds from the start), if any; `cues` are in order and don't overlap.
    static func cue(at time: TimeInterval, in cues: [TranscriptExporter.Cue]) -> Int? {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].end <= time { low = middle + 1 } else { high = middle }
        }
        return low < cues.count && cues[low].start <= time ? low : nil
    }

    /// Text size for a picture `height` pixels tall: about 1/20 of it, so two lines fill a tenth of the screen.
    static func fontSize(forHeight height: CGFloat) -> CGFloat { max(14, (height / 20).rounded()) }

    /// Where the box around text of `textSize` goes in a picture of `size` (Core Image coordinates, origin at the
    /// bottom left): centred, padded by a third of the font size, and lifted a twentieth of the height off the bottom.
    static func boxFrame(textSize: CGSize, fontSize: CGFloat, in size: CGSize) -> CGRect {
        let padding = (fontSize / 3).rounded()
        let width = textSize.width + 2 * padding, height = textSize.height + 2 * padding
        return CGRect(x: ((size.width - width) / 2).rounded(), y: (size.height / 20).rounded(), width: width, height: height)
    }

    /// `text` drawn on its box, placed in a picture of `size`; nil for empty text.
    static func image(of text: String, in size: CGSize) -> CIImage? {
        guard !text.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let fontSize = fontSize(forHeight: size.height)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let bounds = string.boundingRect(with: CGSize(width: size.width * 0.9, height: size.height / 2),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
        let textSize = CGSize(width: bounds.width.rounded(.up), height: bounds.height.rounded(.up))
        let box = boxFrame(textSize: textSize, fontSize: fontSize, in: size)
        guard let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(origin: .zero, size: box.size)
        context.setFillColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: fontSize / 4, cornerHeight: fontSize / 4, transform: nil))
        context.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(with: rect.insetBy(dx: (box.width - textSize.width) / 2, dy: (box.height - textSize.height) / 2),
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY))
    }

    /// Writes `video` with `cues` drawn in to `output` (an .mp4, replaced if there), calling `progress` with 0–1.
    /// Cancelling the task stops it and removes the half-written file. Refuses to write over `video` itself, which
    /// the save panel allows: removing the old output first would delete the video it reads from.
    static func export(_ video: URL, cues: [TranscriptExporter.Cue], to output: URL,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        guard output.standardizedFileURL.resolvingSymlinksInPath() != video.standardizedFileURL.resolvingSymlinksInPath() else {
            throw SubtitledVideoError.failed(String(localized: "Save it under another name, not over the video itself."))
        }
        let asset = AVURLAsset(url: video)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw SubtitledVideoError.noVideo }
        // One drawn cue at a time: frames arrive in order, so each cue is drawn once.
        let drawn = Mutex<(index: Int, image: CIImage?)?>(nil)
        let composition = try await AVVideoComposition.videoComposition(with: asset) { request in
            let frame = request.sourceImage.clampedToExtent()
            let extent = request.sourceImage.extent
            guard let index = cue(at: request.compositionTime.seconds, in: cues) else {
                request.finish(with: request.sourceImage, context: nil)
                return
            }
            let subtitle = drawn.withLock { cached in
                if let cached, cached.index == index { return cached.image }
                let image = image(of: cues[index].text, in: extent.size)
                cached = (index, image)
                return image
            }
            let shifted = subtitle?.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            request.finish(with: (shifted?.composited(over: frame) ?? frame).cropped(to: extent), context: nil)
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw SubtitledVideoError.failed(String(localized: "This Mac can't re-encode the video."))
        }
        session.videoComposition = composition
        try? FileManager.default.removeItem(at: output)
        let states = session.states(updateInterval: 0.5)
        let watcher = Task {
            for await state in states {
                if case .exporting(let fraction) = state { progress(fraction.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: output)
            if Task.isCancelled { throw CancellationError() }
            throw SubtitledVideoError.failed(error.localizedDescription)
        }
    }
}
