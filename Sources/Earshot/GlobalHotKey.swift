import Carbon.HIToolbox
import Foundation

/// A keyboard shortcut that works while other apps are active, so recording can be controlled without
/// switching away from a video (some sites pause when the browser loses focus). Uses Carbon's
/// `RegisterEventHotKey`, which needs no accessibility permission.
@MainActor
final class GlobalHotKey {
    struct Shortcut: Equatable {
        let keyCode: UInt32
        /// Carbon modifier flags (`controlKey`, `optionKey`, …).
        let modifiers: UInt32
        /// How the shortcut is shown in menus and help, e.g. "⌃⌥E".
        let display: String

        static let toggleRecording = Shortcut(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey),
                                              display: "⌃⌥E")
        static let toggleSubtitles = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey),
                                              display: "⌃⌥S")
        static let highlight = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey),
                                        display: "⌃⌥H")
    }

    private static let signature: OSType = 0x4541_5253   // 'EARS'
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var eventHandler: EventHandlerRef?

    let id: UInt32
    private var reference: EventHotKeyRef?

    /// Returns nil if the shortcut is already taken by another app.
    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        Self.installEventHandler()
        id = Self.nextID
        Self.nextID += 1

        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        guard RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID, GetApplicationEventTarget(), 0,
                                  &reference) == noErr else { return nil }
        self.reference = reference
        Self.actions[id] = action
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        Self.actions[id] = nil
    }

    /// Runs the action registered under `id`; called for every hot key press.
    static func fire(_ id: UInt32) {
        actions[id]?()
    }

    private static func installEventHandler() {
        guard eventHandler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else { return OSStatus(eventNotHandledErr) }
            let id = hotKeyID.id
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.fire(id) } }
            return noErr
        }, 1, &pressed, nil, &eventHandler)
    }
}
