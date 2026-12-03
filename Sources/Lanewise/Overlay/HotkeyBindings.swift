import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What a system-wide shortcut does.
enum HotkeyAction: String, CaseIterable, Identifiable {
    case overlay, arrange, bookmark, dragon, baron, copyTimers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overlay: "Overlay on or off"
        case .arrange: "Arrange the tiles"
        case .bookmark: "Mark a moment on the timeline"
        case .dragon: "Mark a Dragon kill"
        case .baron: "Mark a Baron kill"
        case .copyTimers: "Copy enemy spell timers"
        }
    }

    /// Held only while a game is on; the other two work any time.
    var inGameOnly: Bool { self != .overlay && self != .arrange }

    /// ⌃⇧ with a letter, as they have always been.
    var defaultBinding: HotkeyBinding {
        let key: Int
        switch self {
        case .overlay: key = kVK_ANSI_O
        case .arrange: key = kVK_ANSI_M
        case .bookmark: key = kVK_ANSI_B
        case .dragon: key = kVK_ANSI_D
        case .baron: key = kVK_ANSI_N
        case .copyTimers: key = kVK_ANSI_C
        }
        return HotkeyBinding(keyCode: key, control: true, shift: true)
    }
}

/// A key with the modifier keys held with it.
struct HotkeyBinding: Codable, Hashable {
    var keyCode: Int
    var control: Bool
    var option: Bool
    var shift: Bool
    var command: Bool

    static let escapeKeyCode = kVK_Escape

    init(keyCode: Int, control: Bool = false, option: Bool = false, shift: Bool = false, command: Bool = false) {
        self.keyCode = keyCode
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }

    /// The keys of a key press.
    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        self.init(keyCode: Int(event.keyCode), control: flags.contains(.control), option: flags.contains(.option),
                  shift: flags.contains(.shift), command: flags.contains(.command))
    }

    /// A shortcut is taken away from every app while it is held, the game included, so it needs ⌃, ⌥ or ⌘:
    /// a bare key or Shift with a key is something people type.
    var isUsable: Bool { control || option || command }

    var hasModifiers: Bool { control || option || shift || command }

    /// The modifiers the way Carbon's hotkey API wants them.
    var carbonModifiers: UInt32 {
        var value = 0
        if control { value |= controlKey }
        if option { value |= optionKey }
        if shift { value |= shiftKey }
        if command { value |= cmdKey }
        return UInt32(value)
    }

    /// One entry per keycap, modifiers in the order macOS writes them: ["⌃", "⇧", "C"].
    var keys: [String] {
        var keys: [String] = []
        if control { keys.append("⌃") }
        if option { keys.append("⌥") }
        if shift { keys.append("⇧") }
        if command { keys.append("⌘") }
        keys.append(KeyNames.name(for: keyCode))
        return keys
    }

    /// "⌃⇧C", for a sentence.
    var label: String { keys.joined() }

    /// The same keys for a menu item, when the key is a single character (menus can't show the others).
    var keyboardShortcut: KeyboardShortcut? {
        let name = KeyNames.name(for: keyCode)
        guard name.count == 1, let character = name.lowercased().first else { return nil }
        // SwiftUI's, not Carbon's type of the same name.
        var modifiers: SwiftUI.EventModifiers = []
        if control { modifiers.insert(.control) }
        if option { modifiers.insert(.option) }
        if shift { modifiers.insert(.shift) }
        if command { modifiers.insert(.command) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }
}

enum HotkeyBindings {
    /// The other action that already has these keys, if any: two actions can't share a shortcut.
    static func conflict(_ binding: HotkeyBinding, for action: HotkeyAction, current: (HotkeyAction) -> HotkeyBinding) -> HotkeyAction? {
        HotkeyAction.allCases.first { $0 != action && current($0) == binding }
    }

    /// The changed shortcuts as they are kept in the settings, and back. Anything unreadable reads as no changes.
    static func decode(_ data: Data?) -> [String: HotkeyBinding] {
        guard let data, let stored = try? JSONDecoder().decode([String: HotkeyBinding].self, from: data) else { return [:] }
        // An action this version doesn't have is dropped.
        return stored.filter { HotkeyAction(rawValue: $0.key) != nil }
    }

    static func encode(_ bindings: [String: HotkeyBinding]) -> Data? {
        try? JSONEncoder().encode(bindings)
    }
}
