import Foundation

/// Whose names a keyboard's keys go by (owner, 2026-12-16; Android `ui/KeyNames.kt`): a Mac keyboard's (Control ⌃, Option ⌥, Shift ⇧,
/// Command ⌘) or a PC's (Ctrl, Alt, Shift, Win). Every Apple device uses a Mac keyboard's names ([current]); the PC's stay so the table
/// is Android's.
enum KeyPlatform: Sendable, Hashable {
    case mac, pc

    static let current = KeyPlatform.mac
}

/// A modifier key, named per ``KeyPlatform`` by ``KeyNames``.
enum ModifierKey: Sendable, Hashable, CaseIterable { case ctrl, alt, shift, meta }

/// The one table of the keyboard's key names and caps (`KeyNames.kt`): every text and every glyph that names a modifier takes it from
/// here, so the label and the cap drawn next to it always come from the same platform.
enum KeyNames {
    /// The key's name: Control, Option, Shift, Command on a Mac; Ctrl, Alt, Shift, Win on a PC.
    static func name(_ key: ModifierKey, _ platform: KeyPlatform = .current) -> String {
        switch (platform, key) {
        case (.mac, .ctrl): "Control"
        case (.mac, .alt): "Option"
        case (.mac, .shift), (.pc, .shift): "Shift"
        case (.mac, .meta): "Command"
        case (.pc, .ctrl): "Ctrl"
        case (.pc, .alt): "Alt"
        case (.pc, .meta): "Win"
        }
    }

    /// The Mac's symbol of the key (⌃ ⌥ ⇧ ⌘).
    static func macSymbol(_ key: ModifierKey) -> String {
        switch key {
        case .ctrl: "\u{2303}"
        case .alt: "\u{2325}"
        case .shift: "\u{21E7}"
        case .meta: "\u{2318}"
        }
    }

    /// A shortcut of [modifiers] and the [key] (its legend, "M") as text: "Ctrl+Shift+M" on a PC; on a Mac its names and its symbols,
    /// "Control-Shift-M (⌃⇧M)", as macOS menus write it.
    static func shortcut(_ modifiers: [ModifierKey], _ key: String, _ platform: KeyPlatform = .current) -> String {
        let names = modifiers.map { name($0, platform) } + [key]
        switch platform {
        case .pc: return names.joined(separator: "+")
        case .mac: return names.joined(separator: "-") + " (" + modifiers.map(macSymbol).joined() + key + ")"
        }
    }

    /// The cap drawn for [key]: the Mac's own key cap of the shared font (a PC key has no cap of the font; Apple never draws one).
    static func cap(_ key: ModifierKey) -> KeyCap {
        switch key {
        case .ctrl: .control
        case .alt: .option
        case .shift: .shift
        case .meta: .command
        }
    }
}

/// The keyboard shortcut that opens the stream menu on every platform (owner, 2026-12-16; Android `settings/StreamMenuKeyboard.kt`):
/// Control-Shift-M. Not Control-Option: on Czech and other European layouts AltGr is Ctrl+Alt and would collide with typing.
/// Control-Option-Shift-M, the earlier shortcut, still works as a silent alias (``MenuKeyShortcut/completesChord(usage:held:)``).
enum StreamMenuKeyboard {
    static let modifiers: [ModifierKey] = [.ctrl, .shift]

    /// How settings, the tutorial and the hints name the shortcut: "Control-Shift-M (⌃⇧M)" (on a PC "Ctrl+Shift+M").
    static func label(_ platform: KeyPlatform = .current) -> String { KeyNames.shortcut(modifiers, "M", platform) }

    /// The shortcut as one key's legend, for a hint bar: its symbols "⌃⇧M" (on a PC "Ctrl+Shift+M").
    static func legend(_ platform: KeyPlatform = .current) -> String {
        switch platform {
        case .pc: label(platform)
        case .mac: modifiers.map(KeyNames.macSymbol).joined() + "M"
        }
    }

    /// The shortcut's caps: the modifiers' caps, then M.
    static func caps() -> [HintButton] { modifiers.map { .key(KeyNames.cap($0)) } + [.key(.letterM)] }
}
