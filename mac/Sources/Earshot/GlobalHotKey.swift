import AppKit
import Carbon.HIToolbox
import Foundation
import SwiftUI

/// A keyboard shortcut that works while other apps are active, so recording can be controlled without
/// switching away from a video (some sites pause when the browser loses focus). Uses Carbon's
/// `RegisterEventHotKey`, which needs no accessibility permission.
@MainActor
final class GlobalHotKey {
    struct Shortcut: Equatable {
        let keyCode: UInt32
        /// Carbon modifier flags (`controlKey`, `optionKey`, …).
        let modifiers: UInt32
        /// The key's label, e.g. "E" or "F5".
        let keyName: String

        /// How the shortcut is shown in menus and help, e.g. "⌃⌥E".
        var display: String {
            var symbols = ""
            if modifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
            if modifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
            if modifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
            if modifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
            return symbols + keyName
        }

        static let toggleRecording = Shortcut(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey), keyName: "E")
        static let toggleSubtitles = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey), keyName: "S")
        static let highlight = Shortcut(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey), keyName: "H")

        /// Carbon modifier flags for AppKit's.
        static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
            var modifiers = 0
            if flags.contains(.control) { modifiers |= controlKey }
            if flags.contains(.option) { modifiers |= optionKey }
            if flags.contains(.shift) { modifiers |= shiftKey }
            if flags.contains(.command) { modifiers |= cmdKey }
            return UInt32(modifiers)
        }

        /// The same keys for a SwiftUI menu item, so menus show the user's shortcut; nil for keys such as
        /// F5 that menus can't show.
        var keyboardShortcut: KeyboardShortcut? {
            guard keyName.count == 1, let character = keyName.lowercased().first else { return nil }
            var flags: SwiftUI.EventModifiers = []
            if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
            if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
            if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
            if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
            return KeyboardShortcut(KeyEquivalent(character), modifiers: flags)
        }

        /// A global shortcut needs Control or Option. Without either it would swallow normal typing, and with
        /// Command alone (⌘C, ⌘Q) it would take that key away from every app.
        var isUsable: Bool {
            modifiers & UInt32(controlKey | optionKey) != 0
        }
    }

    /// What a global shortcut does; each can be changed in Settings.
    enum Action: String, CaseIterable, Identifiable {
        case toggleRecording
        case toggleSubtitles
        case highlight

        var id: Self { self }

        var defaultShortcut: Shortcut {
            switch self {
            case .toggleRecording: .toggleRecording
            case .toggleSubtitles: .toggleSubtitles
            case .highlight: .highlight
            }
        }

        var title: LocalizedStringResource {
            switch self {
            case .toggleRecording: "Start or Stop"
            case .toggleSubtitles: "Subtitles"
            case .highlight: "Highlight"
            }
        }

        private var key: String { "shortcut.\(rawValue)" }

        /// The user's shortcut, or the default.
        func shortcut(in defaults: UserDefaults = .standard) -> Shortcut {
            guard let stored = defaults.dictionary(forKey: key),
                  let code = stored["keyCode"] as? Int, let modifiers = stored["modifiers"] as? Int,
                  let name = stored["keyName"] as? String else { return defaultShortcut }
            return Shortcut(keyCode: UInt32(code), modifiers: UInt32(modifiers), keyName: name)
        }

        /// Another action already using these keys, if any.
        func conflict(with shortcut: Shortcut, in defaults: UserDefaults = .standard) -> Action? {
            Action.allCases.first { other in
                let existing = other.shortcut(in: defaults)
                return other != self && existing.keyCode == shortcut.keyCode && existing.modifiers == shortcut.modifiers
            }
        }

        func save(_ shortcut: Shortcut?, in defaults: UserDefaults = .standard) {
            guard let shortcut, shortcut != defaultShortcut else {
                defaults.removeObject(forKey: key)
                return
            }
            defaults.set(["keyCode": Int(shortcut.keyCode), "modifiers": Int(shortcut.modifiers), "keyName": shortcut.keyName],
                         forKey: key)
        }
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
