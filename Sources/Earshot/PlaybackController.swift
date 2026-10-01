import AVFoundation
import Observation

/// Plays a transcript's audio from any paragraph, and tracks which paragraph is being heard.
@MainActor
@Observable
final class PlaybackController {
    static let rates: [Float] = [1, 1.25, 1.5, 2]

    private(set) var location: PlaybackLocation?
    private(set) var isPlaying = false
    /// Seconds into the current file.
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    var rate: Float = 1 {
        didSet { if isPlaying { player?.rate = rate } }
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    /// When the audio being heard was recorded, to find its paragraph.
    var currentTime: Date? {
        location.map { $0.fileStart.addingTimeInterval(position) }
    }

    func play(_ target: PlaybackLocation) {
        if location?.url != target.url { load(target.url) }
        location = target
        seek(to: target.offset)
        resume()
    }

    func resume() {
        guard let player else { return }
        player.playImmediately(atRate: rate)
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func seek(to seconds: TimeInterval) {
        position = max(0, seconds)
        player?.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func skip(by seconds: TimeInterval) {
        seek(to: min(max(0, position + seconds), duration > 0 ? duration : .infinity))
    }

    func stop() {
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player = nil
        location = nil
        isPlaying = false
        position = 0
        duration = 0
    }

    private func load(_ url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                                                      queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.position = time.seconds.isFinite ? time.seconds : 0
                if let seconds = player.currentItem?.duration.seconds, seconds.isFinite { self.duration = seconds }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
    }
}
