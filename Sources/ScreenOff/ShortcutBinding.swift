import Foundation

/// One global shortcut the user can re-record: what it is for, where the choice
/// is saved, and the live registration with macOS.
final class ShortcutBinding {
    /// Shown in the menu and in the recording dialog.
    let name: String
    private let defaultsKey: String
    private let action: () -> Void
    private(set) var combo: KeyCombo
    private var hotKey: GlobalHotKey?

    init(name: String, defaultsKey: String, fallback: KeyCombo, action: @escaping () -> Void) {
        self.name = name
        self.defaultsKey = defaultsKey
        self.action = action
        combo = KeyCombo.load(defaultsKey, fallback: fallback)
    }

    /// False when macOS refused the combination, so pressing it does nothing.
    var isLive: Bool { hotKey != nil }

    /// Registers the current combination. Safe to call when already live.
    @discardableResult
    func activate() -> Bool {
        // Release the old registration first: the system refuses a combination
        // this process already holds, which would make re-registering fail.
        hotKey = nil
        hotKey = GlobalHotKey(combo, onPress: action)
        return isLive
    }

    func suspend() { hotKey = nil }

    /// Switches to `newCombo` and remembers it. On refusal the old one stays.
    func change(to newCombo: KeyCombo) -> Bool {
        let previous = combo
        combo = newCombo
        if activate() {
            newCombo.save(as: defaultsKey)
            return true
        }
        combo = previous
        activate()
        return false
    }
}
