import AppKit

/// The "press your new shortcut" dialog.
enum ShortcutPrompt {
    /// Blocks until the user saves or cancels. Returns nil on cancel.
    ///
    /// The caller must unregister the app's global shortcuts first. While one is
    /// registered macOS swallows that combination, so pressing it here would run
    /// its action instead of being recorded.
    static func run(name: String, current: KeyCombo) -> KeyCombo? {
        let alert = NSAlert()
        alert.messageText = "Shortcut for “\(name)”"
        alert.informativeText = "Hold ⌃, ⌥ or ⌘ and press a key. "
            + "Pick something your other apps do not already use."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let label = NSTextField(labelWithString: current.displayString)
        label.alignment = .center
        label.font = .systemFont(ofSize: 22, weight: .medium)
        label.frame = NSRect(x: 0, y: 0, width: 220, height: 30)
        alert.accessoryView = label

        var chosen = current
        // Sees every key press before the dialog does. A press that forms a
        // shortcut is recorded and swallowed; anything else, such as Return or
        // Escape, is passed on so the buttons still work from the keyboard.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let combo = KeyCombo(event: event) else { return event }
            chosen = combo
            label.stringValue = combo.displayString
            return nil
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }

        return alert.runModal() == .alertFirstButtonReturn ? chosen : nil
    }
}
