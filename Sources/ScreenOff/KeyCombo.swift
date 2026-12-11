import AppKit
import Carbon.HIToolbox

/// One keyboard shortcut: a key, plus the modifier keys held down with it.
struct KeyCombo: Codable, Equatable {
    /// A virtual key code is a position on the keyboard, not a character.
    let keyCode: Int
    /// The character that key types with nothing held. The menu draws it, and
    /// listens for it while open. Empty when the key types nothing.
    let menuKey: String
    /// Raw `NSEvent.ModifierFlags`, trimmed to ⌃ ⌥ ⇧ ⌘.
    private let modifierBits: UInt

    private static let recordable: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    // What each shortcut is until the user records something else.
    /// ⌃⌥D
    static let defaultToggle = KeyCombo(keyCode: kVK_ANSI_D, menuKey: "d", modifiers: [.control, .option])
    /// ⌃⌥↑
    static let defaultBrightnessUp = KeyCombo(
        keyCode: kVK_UpArrow, menuKey: "\u{F700}", modifiers: [.control, .option])
    /// ⌃⌥↓
    static let defaultBrightnessDown = KeyCombo(
        keyCode: kVK_DownArrow, menuKey: "\u{F701}", modifiers: [.control, .option])

    init(keyCode: Int, menuKey: String, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.menuKey = menuKey
        modifierBits = modifiers.intersection(KeyCombo.recordable).rawValue
    }

    /// Reads a combination out of a key press. Nil unless ⌃, ⌥ or ⌘ is held,
    /// because a bare key, or Shift plus a key, is ordinary typing.
    init?(event: NSEvent) {
        let held = event.modifierFlags.intersection(KeyCombo.recordable)
        guard !held.isDisjoint(with: [.control, .option, .command]) else { return nil }
        self.init(keyCode: Int(event.keyCode),
                  menuKey: event.characters(byApplyingModifiers: [])?.lowercased() ?? "",
                  modifiers: held)
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierBits) }

    var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.command) { flags |= cmdKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        return UInt32(flags)
    }

    // MARK: - Showing it to the user

    /// For example "⌃⌥D", with the modifiers in the order macOS draws them.
    var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyName
    }

    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private var keyName: String {
        if let name = KeyCombo.keyNames[keyCode] { return name }
        // A key with no glyph of its own reports a control or private-use
        // character, which would draw as nothing at all.
        guard let scalar = menuKey.unicodeScalars.first,
              scalar.properties.generalCategory != .control,
              scalar.properties.generalCategory != .privateUse else { return "Key \(keyCode)" }
        return menuKey.uppercased()
    }

    // MARK: - Remembering the user's choice

    /// The shortcut saved under `key`, or `fallback` if none was ever recorded.
    static func load(_ key: String, fallback: KeyCombo, from defaults: UserDefaults = .standard) -> KeyCombo {
        guard let data = defaults.data(forKey: key),
              let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { return fallback }
        return combo
    }

    func save(as key: String, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: key)
    }
}
