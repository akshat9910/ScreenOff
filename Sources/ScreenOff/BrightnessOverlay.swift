import AppKit

/// The small bubble shown when brightness is changed from the keyboard. macOS
/// only draws its own for displays it can control itself, which excludes the
/// monitors this app talks to.
final class BrightnessOverlay {
    static let shared = BrightnessOverlay()
    private init() {}

    private static let size = NSSize(width: 260, height: 52)
    private static let visibleFor: TimeInterval = 1.4

    private var panel: NSPanel?
    private let bar = LevelBar(frame: NSRect(x: 48, y: 22, width: 150, height: 8))
    private let label = NSTextField(labelWithString: "")
    private var hideTimer: Timer?
    /// Counts calls to `show`, so a fade that was overtaken by a newer press
    /// knows not to hide the bubble.
    private var generation = 0

    func show(level: Int) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        generation += 1

        bar.fraction = CGFloat(level) / 100
        label.stringValue = "\(level)%"

        if let screen = targetScreen() {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - BrightnessOverlay.size.width / 2,
                                         y: area.minY + area.height * 0.12))
        }
        // Going through the animator replaces a fade that is still running.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        // Shows the bubble without making this app the active one.
        panel.orderFrontRegardless()

        hideTimer?.invalidate()
        let timer = Timer(timeInterval: BrightnessOverlay.visibleFor, repeats: false) { [weak self] _ in
            self?.fadeOut()
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func fadeOut() {
        guard let panel else { return }
        let fading = generation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.generation == fading { panel.orderOut(nil) }
        })
    }

    /// The bubble belongs on a screen whose brightness actually changed.
    private func targetScreen() -> NSScreen? {
        func isExternal(_ screen: NSScreen) -> Bool {
            guard let number = screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) == 0
        }
        if let main = NSScreen.main, isExternal(main) { return main }
        return NSScreen.screens.first(where: isExternal) ?? NSScreen.main
    }

    private func makePanel() -> NSPanel {
        let frame = NSRect(origin: .zero, size: BrightnessOverlay.size)
        // Borderless and non-activating: it never takes keyboard focus, and
        // clicks pass straight through it.
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let background = NSVisualEffectView(frame: frame)
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.appearance = NSAppearance(named: .vibrantDark)
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true

        let icon = NSImageView(frame: NSRect(x: 16, y: 15, width: 22, height: 22))
        icon.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Brightness")
        icon.contentTintColor = .white
        background.addSubview(icon)

        background.addSubview(bar)

        label.frame = NSRect(x: 204, y: 17, width: 44, height: 18)
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        background.addSubview(label)

        panel.contentView = background
        return panel
    }
}

/// A rounded track with the filled part drawn over it.
private final class LevelBar: NSView {
    var fraction: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        guard fraction > 0 else { return }
        var filled = bounds
        // Never narrower than a circle, or a low level would draw as a sliver.
        filled.size.width = max(bounds.height, bounds.width * min(fraction, 1))
        NSColor.white.setFill()
        NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
    }
}
