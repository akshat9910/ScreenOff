import AppKit

/// The brightness slider that sits inside the menu.
final class BrightnessSliderView: NSView {
    private static let size = NSSize(width: 250, height: 30)

    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let label = NSTextField(labelWithString: "")
    private let onMove: (_ level: Int, _ released: Bool) -> Void

    /// `onMove` runs for every step while the slider is dragged, and once more
    /// with `released` true when the mouse button comes up.
    init(level: Int, onMove: @escaping (_ level: Int, _ released: Bool) -> Void) {
        self.onMove = onMove
        let size = BrightnessSliderView.size
        super.init(frame: NSRect(origin: .zero, size: size))
        // The menu stretches the view to its own width.
        autoresizingMask = [.width]

        let icon = NSImageView(frame: NSRect(x: 16, y: 7, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: "Brightness")
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)

        slider.frame = NSRect(x: 40, y: 5, width: size.width - 40 - 56, height: 20)
        slider.autoresizingMask = [.width]
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(moved)
        addSubview(slider)

        label.frame = NSRect(x: size.width - 52, y: 7, width: 38, height: 16)
        label.autoresizingMask = [.minXMargin]
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.textColor = .secondaryLabelColor
        addSubview(label)

        show(level)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ level: Int) {
        label.stringValue = "\(level)%"
        // Leave the knob alone when it is already there, so a drag in progress
        // is not nudged onto a whole number under the user's hand.
        if Int(slider.doubleValue.rounded()) != level { slider.doubleValue = Double(level) }
    }

    @objc private func moved() {
        let level = Int(slider.doubleValue.rounded())
        label.stringValue = "\(level)%"
        onMove(level, NSApp.currentEvent?.type == .leftMouseUp)
    }
}
