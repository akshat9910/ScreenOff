import AppKit
import DisplayKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Posted by a second copy of the app just before it exits, so launching from
    /// Spotlight while already running opens the menu instead of doing nothing.
    static let showMenuNotification = Notification.Name("io.github.akshat9910.screenoff.showMenu")

    private var statusItem: NSStatusItem!
    private let coordinator = Coordinator.shared
    private var toggleCombo = KeyCombo.loadToggle()
    /// Nil when the system refused the shortcut; the menu then stops advertising it.
    private var toggleHotKey: GlobalHotKey?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.toolTip = "ScreenOff — turn the built-in display off while docked"

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        DistributedNotificationCenter.default().addObserver(
            forName: AppDelegate.showMenuNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.shared.info("a second launch was blocked; opening the menu instead")
            self?.statusItem.button?.performClick(nil)
        }

        coordinator.onChange = { [weak self] in self?.refreshStatusIcon() }
        coordinator.onUserActionError = { [weak self] message in self?.presentError(message) }
        coordinator.start()
        refreshStatusIcon()

        if registerShortcut(toggleCombo) {
            Log.shared.info("shortcut registered: \(toggleCombo.displayString) toggles the built-in display")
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
        if toggleHotKey != nil {
            toggle.keyEquivalent = toggleCombo.menuKey
            toggle.keyEquivalentModifierMask = toggleCombo.modifiers
        }
        menu.addItem(toggle)

        if !snapshot.builtinIsOff {
            if snapshot.apiAvailable && snapshot.externalCount == 0 {
                menu.addItem(note("Connect an external monitor first — otherwise"))
                menu.addItem(note("you would be left with no screen at all."))
            }
        }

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
        menu.addItem(action("Change Shortcut…", #selector(changeShortcut), enabled: true))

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

    /// Makes `combo` the live shortcut. On refusal nothing is registered at all.
    @discardableResult
    private func registerShortcut(_ combo: KeyCombo) -> Bool {
        // Release the old registration first: the system refuses a combination
        // this process already holds, which would make re-registering fail.
        toggleHotKey = nil
        toggleHotKey = GlobalHotKey(combo) { [weak self] in self?.toggleFromShortcut() }
        guard toggleHotKey != nil else { return false }
        toggleCombo = combo
        return true
    }

    @objc private func changeShortcut() {
        let previous = toggleCombo
        // Stand down while recording, or pressing the current shortcut would
        // toggle the display instead of landing in the dialog.
        toggleHotKey = nil
        NSApp.activate(ignoringOtherApps: true)
        let chosen = ShortcutPrompt.run(current: previous) ?? previous

        if registerShortcut(chosen) {
            guard chosen != previous else { return }
            chosen.saveAsToggle()
            Log.shared.info("shortcut changed: \(previous.displayString) -> \(chosen.displayString)")
            return
        }

        registerShortcut(previous)
        guard chosen != previous else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "That shortcut could not be used"
        alert.informativeText = "macOS refused \(chosen.displayString). "
            + "The shortcut is still \(previous.displayString)."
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

        Display API: \(symbol?.symbolName ?? "unavailable") (\(symbol?.libraryName ?? "-"))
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
