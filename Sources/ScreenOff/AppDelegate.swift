import AppKit
import DisplayKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Posted by a second copy of the app just before it exits, so launching from
    /// Spotlight while already running opens the menu instead of doing nothing.
    static let showMenuNotification = Notification.Name("io.github.akshat9910.screenoff.showMenu")

    private var statusItem: NSStatusItem!
    private let coordinator = Coordinator.shared
    private let brightness = BrightnessController.shared

    private lazy var toggleShortcut = ShortcutBinding(
        name: "Turn Display Off / On", defaultsKey: "toggleShortcut", fallback: .defaultToggle
    ) { [weak self] in self?.toggleFromShortcut() }
    private lazy var brightnessUpShortcut = ShortcutBinding(
        name: "Brightness Up", defaultsKey: "brightnessUpShortcut", fallback: .defaultBrightnessUp
    ) { [weak self] in self?.stepBrightness(+1) }
    private lazy var brightnessDownShortcut = ShortcutBinding(
        name: "Brightness Down", defaultsKey: "brightnessDownShortcut", fallback: .defaultBrightnessDown
    ) { [weak self] in self?.stepBrightness(-1) }
    private lazy var shortcuts = [toggleShortcut, brightnessUpShortcut, brightnessDownShortcut]

    // The brightness part of the menu, kept so it can change while the menu is open.
    private var brightnessSlider: BrightnessSliderView?
    private var brightnessSliderItem: NSMenuItem?
    private var brightnessTypeItem: NSMenuItem?
    private var brightnessNoteItem: NSMenuItem?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.toolTip = "ScreenOff — built-in display off, external monitor brightness"

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        DistributedNotificationCenter.default().addObserver(
            forName: AppDelegate.showMenuNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.shared.info("a second launch was blocked; opening the menu instead")
            self?.statusItem.button?.performClick(nil)
        }

        coordinator.onChange = { [weak self] in
            self?.refreshStatusIcon()
            self?.refreshBrightnessAfterDisplayChange()
        }
        coordinator.onUserActionError = { [weak self] message in self?.presentError(message) }
        coordinator.start()
        refreshStatusIcon()

        brightness.onChange = { [weak self] in self?.syncBrightnessItems() }
        brightness.refresh()

        for shortcut in shortcuts where shortcut.activate() {
            Log.shared.info("shortcut registered: \(shortcut.combo.displayString) — \(shortcut.name)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }

    // MARK: - Menu bar icon

    private func refreshStatusIcon() {
        guard let button = statusItem.button else { return }
        let snapshot = coordinator.currentSnapshot()
        let names = snapshot.builtinIsOff
            ? ["laptopcomputer.slash", "eye.slash", "moon.fill"]
            : ["laptopcomputer", "display", "desktopcomputer"]

        if let image = firstAvailableSymbol(names) {
            button.image = image
            button.title = ""
        } else {
            // No SF Symbol resolved on this OS build; fall back to plain text so
            // the item is never invisible.
            button.image = nil
            button.title = snapshot.builtinIsOff ? "▪︎" : "▫︎"
        }
        button.appearsDisabled = !snapshot.apiAvailable
    }

    private func firstAvailableSymbol(_ names: [String]) -> NSImage? {
        for name in names {
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: "ScreenOff") else { continue }
            image.isTemplate = true
            return image
        }
        return nil
    }

    // MARK: - Menu construction

    func menuNeedsUpdate(_ menu: NSMenu) {
        let snapshot = coordinator.currentSnapshot()
        menu.removeAllItems()

        if !snapshot.apiAvailable {
            menu.addItem(header("Not supported on this macOS build"))
            menu.addItem(note("The private display API this app relies on could not be found."))
        } else {
            menu.addItem(header(snapshot.builtinIsOff
                ? "Built-in display is OFF"
                : "Built-in display is on"))
        }

        let toggle = snapshot.builtinIsOff
            ? action("Turn On Built-in Display", #selector(turnOn), enabled: true)
            : action("Turn Off Built-in Display", #selector(turnOff), enabled: snapshot.canTurnOff)
        if toggleShortcut.isLive {
            toggle.keyEquivalent = toggleShortcut.combo.menuKey
            toggle.keyEquivalentModifierMask = toggleShortcut.combo.modifiers
        }
        menu.addItem(toggle)

        if !snapshot.builtinIsOff {
            if snapshot.apiAvailable && snapshot.externalCount == 0 {
                menu.addItem(note("Connect an external monitor first — otherwise"))
                menu.addItem(note("you would be left with no screen at all."))
            }
        }

        addBrightnessSection(to: menu, externalCount: snapshot.externalCount)

        menu.addItem(.separator())
        menu.addItem(header("Displays"))
        for display in snapshot.displays {
            let marker = display.isBuiltin ? "▪︎" : "▫︎"
            menu.addItem(note("\(marker)  \(display.name) — \(display.detail)"))
        }
        if snapshot.builtinIsOff {
            menu.addItem(note("▪︎  Built-in Display — disconnected"))
        }

        menu.addItem(.separator())
        menu.addItem(note("Always on: the built-in display comes back the"))
        menu.addItem(note("instant the last monitor is unplugged."))

        let keepOff = action("Keep Off After Sleep / Wake", #selector(toggleKeepOff), enabled: true)
        keepOff.state = snapshot.keepOffAcrossWake ? .on : .off
        menu.addItem(keepOff)

        if isRunningFromAppBundle {
            let launch = action("Launch at Login", #selector(toggleLaunchAtLogin), enabled: true)
            launch.state = launchAtLoginEnabled ? .on : .off
            menu.addItem(launch)
        }
        menu.addItem(shortcutsItem())

        menu.addItem(.separator())
        menu.addItem(action("Reveal Log in Finder", #selector(revealLog), enabled: true))
        menu.addItem(action("Copy Rescue Command", #selector(copyRescueCommand), enabled: true))
        menu.addItem(action("About ScreenOff", #selector(showAbout), enabled: true))
        menu.addItem(.separator())

        let quit = action("Quit ScreenOff", #selector(quitApp), enabled: true)
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func header(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }

    private func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    // MARK: - Brightness section of the menu

    private func addBrightnessSection(to menu: NSMenu, externalCount: Int) {
        brightnessSlider = nil
        brightnessSliderItem = nil
        brightnessTypeItem = nil
        brightnessNoteItem = nil
        // No external monitor, nothing to adjust.
        guard externalCount > 0 else { return }

        menu.addItem(.separator())
        menu.addItem(header("External brightness"))

        let slider = BrightnessSliderView(level: brightness.level ?? 0) { [weak self] level, released in
            // Mid-drag the monitor is left alone; it hears the value once the
            // slider rests or is let go.
            if released { self?.brightness.set(level) } else { self?.brightness.setWhenSteady(level) }
        }
        let sliderItem = NSMenuItem()
        sliderItem.view = slider
        menu.addItem(sliderItem)

        let typeItem = action("Set Brightness…", #selector(typeBrightness), enabled: true)
        menu.addItem(typeItem)

        let noteItem = note("This monitor does not accept brightness commands.")
        menu.addItem(noteItem)

        brightnessSlider = slider
        brightnessSliderItem = sliderItem
        brightnessTypeItem = typeItem
        brightnessNoteItem = noteItem
        syncBrightnessItems()

        // The level may have been changed with the monitor's own buttons since
        // the last look. The answer arrives while the menu is already open.
        brightness.refresh()
    }

    /// Shows either the slider or the "does not accept" note, never both, and
    /// neither while the monitor has not been asked yet.
    private func syncBrightnessItems() {
        let level = brightness.level
        brightnessSliderItem?.isHidden = level == nil
        brightnessTypeItem?.isHidden = level == nil
        brightnessNoteItem?.isHidden = level != nil || !brightness.hasAsked
        if let level { brightnessSlider?.show(level) }
    }

    /// A monitor that was just plugged in, or is re-syncing because the built-in
    /// panel went away, can take a moment before it answers. Ask now and again
    /// shortly after.
    private func refreshBrightnessAfterDisplayChange() {
        brightness.refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.brightness.refresh()
        }
    }

    // MARK: - Shortcuts submenu

    private func shortcutsItem() -> NSMenuItem {
        let submenu = NSMenu()
        submenu.addItem(header("Click a shortcut to change it"))
        for shortcut in shortcuts {
            let title = "\(shortcut.name):  \(shortcut.combo.displayString)"
                + (shortcut.isLive ? "" : "  (not active)")
            let item = action(title, #selector(changeShortcut(_:)), enabled: true)
            item.representedObject = shortcut
            submenu.addItem(item)
        }

        submenu.addItem(.separator())
        submenu.addItem(header("Brightness change per press"))
        for choice in BrightnessController.stepChoices {
            let item = action("\(choice)%", #selector(chooseBrightnessStep(_:)), enabled: true)
            item.tag = choice
            item.state = choice == brightness.stepSize ? .on : .off
            submenu.addItem(item)
        }

        let parent = NSMenuItem(title: "Shortcuts", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    // MARK: - Menu actions

    @objc private func turnOff() { coordinator.requestTurnOff() }
    @objc private func turnOn() { coordinator.requestTurnOn() }

    /// The shortcut can be pressed at any time, including when the menu item
    /// would be greyed out. Apply the same rule here, and beep rather than raise
    /// an alert, because a stray key press should not steal focus.
    private func toggleFromShortcut() {
        let snapshot = coordinator.currentSnapshot()
        guard snapshot.builtinIsOff || snapshot.canTurnOff else {
            Log.shared.info("shortcut ignored: the built-in display cannot be turned off right now "
                          + "(externals=\(snapshot.externalCount) api=\(snapshot.apiAvailable))")
            NSSound.beep()
            return
        }
        Log.shared.info("shortcut pressed")
        coordinator.requestToggle()
    }

    /// One press of a brightness shortcut. `direction` is +1 or -1.
    private func stepBrightness(_ direction: Int) {
        brightness.step(direction) { result in
            switch result {
            case .changed(let level), .atLimit(let level):
                BrightnessOverlay.shared.show(level: level)
            case .unavailable:
                Log.shared.info("brightness shortcut ignored: no external monitor answers")
                NSSound.beep()
            }
        }
    }

    /// Jumps straight to a typed level, which is one command to the monitor.
    @objc private func typeBrightness() {
        guard let current = brightness.level else { return }
        NSApp.activate(ignoringOtherApps: true)
        guard let level = BrightnessPrompt.run(current: current) else { return }
        Log.shared.info("brightness typed: \(current)% -> \(level)%")
        brightness.set(level)
    }

    @objc private func chooseBrightnessStep(_ sender: NSMenuItem) {
        brightness.stepSize = sender.tag
        Log.shared.info("brightness step = \(sender.tag)%")
    }

    @objc private func changeShortcut(_ sender: NSMenuItem) {
        guard let shortcut = sender.representedObject as? ShortcutBinding else { return }
        let previous = shortcut.combo
        // Stand all of them down while recording. macOS swallows a registered
        // combination, so pressing one would run its action instead of landing
        // in the dialog.
        shortcuts.forEach { $0.suspend() }
        NSApp.activate(ignoringOtherApps: true)
        let chosen = ShortcutPrompt.run(name: shortcut.name, current: previous)

        // The others go back first, so that a combination one of them already
        // uses is refused below instead of being taken away from it.
        for other in shortcuts where other !== shortcut { other.activate() }

        guard let chosen, chosen != previous else {
            shortcut.activate()
            return
        }
        if shortcut.change(to: chosen) {
            Log.shared.info("shortcut changed: \(shortcut.name) "
                          + "\(previous.displayString) -> \(chosen.displayString)")
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "That shortcut could not be used"
        alert.informativeText = "macOS refused \(chosen.displayString). It may already belong to "
            + "another ScreenOff shortcut.\n\n“\(shortcut.name)” is still \(previous.displayString)."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func toggleKeepOff() {
        coordinator.setKeepOffAcrossWake(!coordinator.currentSnapshot().keepOffAcrossWake)
    }

    @objc private func revealLog() {
        NSWorkspace.shared.selectFile(Log.fileURL.path,
                                      inFileViewerRootedAtPath: Log.fileURL.deletingLastPathComponent().path)
    }

    @objc private func copyRescueCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rescueCommand, forType: .string)
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func showAbout() {
        let symbol = PrivateDisplayAPI.resolved
        let alert = NSAlert()
        alert.messageText = "ScreenOff \(appVersion)"
        alert.informativeText = """
        Disconnects your MacBook's built-in display while an external monitor is \
        attached, with the lid open. The panel is really removed from the display \
        list, not just dimmed, so nothing renders to it.

        The built-in display comes back automatically when the last external \
        monitor is unplugged, when the app quits, and — via a separate watchdog \
        process — even if the app is force-killed.

        It can also set the brightness of external monitors, by sending them the \
        same command their own buttons do.

        Display API: \(symbol?.symbolName ?? "unavailable") (\(symbol?.libraryName ?? "-"))
        Brightness API: \(PrivateI2CAPI.isAvailable ? "IOAVService" : "unavailable")
        Change scope: forSession — a reboot always restores the panel.
        Log: \(Log.fileURL.path)
        State: \(StateStore.fileURL.path)

        If the screen is ever stuck off, run this in Terminal:
        \(rescueCommand)
        """
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Rescue Command")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { copyRescueCommand() }
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "ScreenOff could not change the display"
        alert.informativeText = message + "\n\nSee the log for detail:\n\(Log.fileURL.path)"
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Environment

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private var rescueCommand: String {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let directory = executable.deletingLastPathComponent()
        for name in ["screenoff-fix", "ScreenOffFix"] {
            let candidate = directory.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate.path }
        }
        return "/Applications/ScreenOff.app/Contents/MacOS/screenoff-fix"
    }

    // MARK: - Launch at login

    private var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if launchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
                Log.shared.info("launch at login disabled")
            } else {
                try SMAppService.mainApp.register()
                Log.shared.info("launch at login enabled")
            }
        } catch {
            presentError("Could not change Launch at Login: \(error.localizedDescription)")
        }
    }
}
