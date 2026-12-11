import AppKit

/// The "type the brightness you want" dialog. Jumping straight to a level costs
/// the monitor one command, where stepping there with a shortcut costs one per
/// press.
enum BrightnessPrompt {
    /// Blocks until the user confirms or cancels. Returns 0...100, or nil when
    /// cancelled or when what was typed is not a number.
    static func run(current: Int) -> Int? {
        let alert = NSAlert()
        alert.messageText = "Set Brightness"
        alert.informativeText = "Type a level from 0 to 100 and press Return."
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(string: "\(current)")
        field.frame = NSRect(x: 0, y: 0, width: 90, height: 24)
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        alert.accessoryView = field
        // Puts the cursor in the box with the old value selected, so typing
        // replaces it straight away.
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard let level = parse(field.stringValue) else {
            NSSound.beep()
            return nil
        }
        return level
    }

    /// "25", " 25 ", "25%" and "25.4" all mean 25. Out-of-range numbers are
    /// pulled to the nearest end. Anything that is not a number is nil.
    static func parse(_ text: String) -> Int? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        if cleaned.hasSuffix("%") {
            cleaned = String(cleaned.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        // `Double` also accepts "nan" and "inf", which are not levels.
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return Int(min(max(value.rounded(), 0), 100))
    }
}
