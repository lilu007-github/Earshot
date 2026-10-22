import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import Earshot

struct SubtitledVideoTests {
    typealias Cue = TranscriptExporter.Cue

    @Test func isNamedBySubtitleLanguageBesideTheVideo() {
        let video = URL(filePath: "/Movies/Episode 1.mov")
        #expect(SubtitledVideo.url(for: video, languages: "zh") == URL(filePath: "/Movies/Episode 1.zh-subtitled.mp4"))
        #expect(SubtitledVideo.url(for: video, languages: "ja-zh", in: URL(filePath: "/Downloads"))
            == URL(filePath: "/Downloads/Episode 1.ja-zh-subtitled.mp4"))
    }

    @Test func tellsVideoFromAudio() {
        #expect(SubtitledVideo.isVideo(URL(filePath: "/a.mp4")) && SubtitledVideo.isVideo(URL(filePath: "/a.MOV")))
        #expect(!SubtitledVideo.isVideo(URL(filePath: "/a.m4a")) && !SubtitledVideo.isVideo(URL(filePath: "/a.mp3")))
        #expect(!SubtitledVideo.isVideo(URL(filePath: "/a")))
    }

    @Test func findsTheCueShowingAtATime() {
        let cues = [Cue(start: 1, end: 2, text: "a"), Cue(start: 2, end: 3, text: "b"), Cue(start: 5, end: 6, text: "c")]
        #expect(SubtitledVideo.cue(at: 0.5, in: cues) == nil)
        #expect(SubtitledVideo.cue(at: 1, in: cues) == 0)
        #expect(SubtitledVideo.cue(at: 2, in: cues) == 1)   // the end belongs to the next cue
        #expect(SubtitledVideo.cue(at: 4, in: cues) == nil)   // between paragraphs
        #expect(SubtitledVideo.cue(at: 5.9, in: cues) == 2)
        #expect(SubtitledVideo.cue(at: 6, in: cues) == nil)
        #expect(SubtitledVideo.cue(at: 1, in: []) == nil)
    }

    @Test func sizesTextToThePictureAndCentresItNearTheBottom() {
        #expect(SubtitledVideo.fontSize(forHeight: 1080) == 54)
        #expect(SubtitledVideo.fontSize(forHeight: 120) == 14)   // still readable on a tiny video
        let box = SubtitledVideo.boxFrame(textSize: CGSize(width: 400, height: 60), fontSize: 54, in: CGSize(width: 1920, height: 1080))
        #expect(box == CGRect(x: 742, y: 54, width: 436, height: 96))
    }

    @Test func drawsTextOnABoxInsideThePicture() throws {
        let size = CGSize(width: 1280, height: 720)
        let image = try #require(SubtitledVideo.image(of: "你好，世界\nHello, world", in: size))
        #expect(CGRect(origin: .zero, size: size).contains(image.extent))
        #expect(image.extent.minY == 36 && abs(image.extent.midX - 640) <= 1)
        #expect(image.extent.height > 2 * SubtitledVideo.fontSize(forHeight: 720))   // two lines
        #expect(SubtitledVideo.image(of: "", in: size) == nil)
    }

    @Test func drawsSubtitlesOnlyWhileTheirCueShows() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Clip.mp4")
        try await Self.makeGreyVideo(at: video)
        let output = folder.appending(path: "Clip.zh-subtitled.mp4")
        let progress = Mutex(0.0)
        try await SubtitledVideo.export(video, cues: [Cue(start: 0, end: 2, text: "你好")], to: output) { value in
            progress.withLock { $0 = max($0, value) }
        }
        let asset = AVURLAsset(url: output)
        #expect(try await asset.load(.duration).seconds >= 3.9)
        #expect(try await !asset.loadTracks(withMediaType: .video).isEmpty)
        // Inside the box's bottom padding, the grey shows darkened while the cue is on and plain after.
        #expect(try await Self.brightness(of: output, at: 1, x: 160, y: 168) < 90)
        #expect(try await Self.brightness(of: output, at: 3, x: 160, y: 168) > 110)
    }

    @Test func refusesAudioWithoutAPicture() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "Talk.m4a")
        try Self.makeSilentAudio(at: audio)
        await #expect(throws: SubtitledVideoError.self) {
            try await SubtitledVideo.export(audio, cues: [], to: folder.appending(path: "out.mp4"))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "out.mp4").path(percentEncoded: false)))
    }

    /// The save panel lets the user pick the video itself and confirm Replace; removing the old output first then
    /// deleted the video before it was read.
    @Test func refusesToWriteOverTheVideoItself() async throws {
        let folder = try Self.makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appending(path: "Clip.mp4")
        try await Self.makeGreyVideo(at: video)
        await #expect(throws: SubtitledVideoError.self) {
            try await SubtitledVideo.export(video, cues: [Cue(start: 0, end: 1, text: "a")], to: folder.appending(path: "./Clip.mp4"))
        }
        #expect(FileManager.default.fileExists(atPath: video.path(percentEncoded: false)))
    }

    // MARK: - Helpers

    static func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "EarshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Four seconds of plain mid-grey, 320 × 180, ten frames a second.
    static func makeGreyVideo(at url: URL) async throws {
        let (width, height) = (320, 180)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<40 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), 128, CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    static func makeSilentAudio(at url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000,
                                                              AVNumberOfChannelsKey: 1])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        try file.write(from: buffer)
    }

    /// The grey level (0–255) of the pixel at `x`, `y` (from the top left) of the frame at `seconds`.
    static func brightness(of video: URL, at seconds: Double, x: Int, y: Int) async throws -> Int {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Shift the image so the wanted pixel lands on the one-pixel context (Core Graphics counts from the bottom).
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3
    }
}
