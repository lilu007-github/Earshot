import CoreAudio
import Foundation

/// Watches system-wide audio device settings, such as the default output changing when AirPods connect.
/// Core Audio often reports one change several times in a row, so notifications are coalesced and
/// `onChange` runs once, on the main queue, after things settle.
final class AudioDeviceObserver: @unchecked Sendable {
    private let selectors: [AudioObjectPropertySelector]
    private let delay: TimeInterval
    private let onChange: () -> Void
    private let queue = DispatchQueue(label: "Earshot.AudioDeviceObserver")
    private var listener: AudioObjectPropertyListenerBlock?
    private var pending: DispatchWorkItem?

    init(selectors: [AudioObjectPropertySelector], delay: TimeInterval = 0.3, onChange: @escaping () -> Void) {
        self.selectors = selectors
        self.delay = delay
        self.onChange = onChange
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.propertyChanged() }
        self.listener = listener
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        }
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        guard let listener else { return }
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
        }
        self.listener = nil
        queue.sync { pending?.cancel() }
    }

    /// Called for every Core Audio notification; schedules a single `onChange`.
    func propertyChanged() {
        queue.async { [self] in
            pending?.cancel()
            let work = DispatchWorkItem { [onChange] in DispatchQueue.main.async(execute: onChange) }
            pending = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
