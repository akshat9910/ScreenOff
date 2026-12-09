import AppKit
import CoreGraphics
import DisplayKit
import Foundation

/// C callback handed to CoreGraphics. It runs on whichever thread WindowServer
/// notifies, and it must not touch display configuration itself, so it only
/// hands off to the coordinator.
private func displayReconfigured(display: CGDirectDisplayID,
                                 flags: CGDisplayChangeSummaryFlags,
                                 userInfo: UnsafeMutableRawPointer?) {
    if flags.contains(.beginConfigurationFlag) { return }
    let captured = flags
    DispatchQueue.main.async {
        Coordinator.shared.displayConfigurationChanged(display: display, flags: captured)
    }
}

private func describe(_ flags: CGDisplayChangeSummaryFlags) -> String {
    var names: [String] = []
    let table: [(CGDisplayChangeSummaryFlags, String)] = [
        (.beginConfigurationFlag, "begin"), (.movedFlag, "moved"),
        (.setMainFlag, "setMain"), (.setModeFlag, "setMode"),
        (.addFlag, "added"), (.removeFlag, "removed"),
        (.enabledFlag, "enabled"), (.disabledFlag, "disabled"),
        (.mirrorFlag, "mirrored"), (.unMirrorFlag, "unmirrored"),
        (.desktopShapeChangedFlag, "desktopShapeChanged"),
    ]
    for (flag, name) in table where flags.contains(flag) { names.append(name) }
    return names.isEmpty ? "none" : names.joined(separator: "|")
}

/// The single decision-maker. Every event — a menu click, a monitor unplug, a
/// wake from sleep, a one-second safety tick — funnels into `reconcile`, which
/// compares "what the user asked for" against "what the hardware is doing" and
/// closes the gap.
final class Coordinator {
    static let shared = Coordinator()
    private init() {}

    private let controller = DisplayController.shared
    private let store = StateStore.shared
    /// Display mutations are serialized here so two events can never fight.
    private let controlQueue = DispatchQueue(label: "screenoff.control")

    private var watchdog: Process?
    private var safetyTimer: Timer?
    private var reapplyTimestamps: [Date] = []
    private let reapplyLimit = 5
    private let reapplyWindow: TimeInterval = 60

    /// Set by the app layer to refresh the menu bar.
    var onChange: (() -> Void)?
    /// Set by the app layer to surface a failure the user should see.
    var onUserActionError: ((String) -> Void)?

    // MARK: - Lifecycle

    func start() {
        let symbol = PrivateDisplayAPI.resolved
        Log.shared.info("ScreenOff starting — API=\(symbol?.symbolName ?? "UNAVAILABLE") "
                      + "lib=\(symbol?.libraryName ?? "-")")
        Log.shared.info("initial displays:\n\(DisplayInfo.stateSummary())")

        CGDisplayRegisterReconfigurationCallback(displayReconfigured, nil)

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification,
                           object: nil, queue: .main) { [weak self] _ in
            Log.shared.info("system woke from sleep")
            // WindowServer needs a moment to finish re-attaching panels.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self?.reconcile(reason: "wake")
            }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                           object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self?.reconcile(reason: "screensDidWake")
            }
        }

        // Automation and test hook. Lets another process drive the toggle without
        // a menu click: `screenoff-fix --tell off|on|toggle`.
        for (name, handler) in [
            (Coordinator.turnOffNotification, { [weak self] in self?.requestTurnOff() }),
            (Coordinator.turnOnNotification, { [weak self] in self?.requestTurnOn() }),
            (Coordinator.toggleNotification, { [weak self] in self?.requestToggle() }),
        ] {
            DistributedNotificationCenter.default().addObserver(
                forName: name, object: nil, queue: .main
            ) { _ in
                Log.shared.info("received external command: \(name.rawValue)")
                handler()
            }
        }

        // Catches anything the callback misses, and adopts leftover state from
        // a previous crashed run.
        safetyTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.reconcile(reason: "tick")
        }
        safetyTimer?.tolerance = 0.25

        reconcile(reason: "launch")
    }

    /// Called from `applicationWillTerminate`. Blocks until the panel is back.
    func shutdown() {
        Log.shared.info("ScreenOff terminating")
        safetyTimer?.invalidate()
        let state = store.load()
        guard state.builtinIsOff else {
            stopWatchdog()
            return
        }
        Log.shared.info("quitting while panel is off — restoring first")
        controlQueue.sync { self.performRestore(clearIntent: true) }
    }

    // MARK: - Events

    func displayConfigurationChanged(display: CGDirectDisplayID, flags: CGDisplayChangeSummaryFlags) {
        Log.shared.info("display reconfigured: id=\(display) flags=\(describe(flags))")
        reconcile(reason: "reconfigure")
    }

    func reconcile(reason: String) {
        controlQueue.async { self.reconcileNow(reason: reason) }
    }

    // MARK: - User actions

    static let turnOffNotification = Notification.Name("io.github.akshat9910.screenoff.turnOff")
    static let turnOnNotification = Notification.Name("io.github.akshat9910.screenoff.turnOn")
    static let toggleNotification = Notification.Name("io.github.akshat9910.screenoff.toggle")

    /// User requests that are queued or still running. Main thread only.
    private var userRequestsInFlight = 0

    func requestToggle() {
        // The panel takes a second or two to switch, which is long enough to
        // press a shortcut twice. Honouring the second press would undo the
        // first, so a toggle that arrives mid-switch is dropped. Explicit on and
        // off requests are never dropped.
        guard userRequestsInFlight == 0 else {
            Log.shared.info("toggle ignored: the previous request is still in progress")
            return
        }
        if store.load().builtinIsOff { requestTurnOn() } else { requestTurnOff() }
    }

    func requestTurnOff() {
        userRequestsInFlight += 1
        controlQueue.async {
            self.performTurnOff(userInitiated: true)
            DispatchQueue.main.async { self.userRequestsInFlight -= 1 }
        }
    }

    func requestTurnOn() {
        // Deliberately does NOT clear `builtinIsOff` up front. If the restore
        // failed after the intent was cleared, the watchdog would read "the
        // panel is supposed to be on", stand down, and leave the screen dark.
        // `performRestore` clears the intent only once the panel is verifiably
        // back. Nothing can interleave, because this is a serial queue.
        userRequestsInFlight += 1
        controlQueue.async {
            self.performRestore(clearIntent: true, userInitiated: true)
            DispatchQueue.main.async { self.userRequestsInFlight -= 1 }
        }
    }

    func setKeepOffAcrossWake(_ value: Bool) {
        _ = store.mutate { $0.keepOffAcrossWake = value }
        Log.shared.info("keepOffAcrossWake = \(value)")
        notifyUI()
    }

    // MARK: - Read-only view for the menu

    struct Snapshot {
        var builtinIsOff: Bool
        var builtinIsDrawable: Bool
        var externalCount: Int
        var apiAvailable: Bool
        var keepOffAcrossWake: Bool
        var displays: [(id: CGDirectDisplayID, name: String, detail: String, isBuiltin: Bool)]

        /// Turning off needs a working API and a monitor left to look at.
        var canTurnOff: Bool { apiAvailable && externalCount > 0 }
    }

    func currentSnapshot() -> Snapshot {
        let state = store.load()
        let screensByID = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, String)? in
                guard let number = screen.deviceDescription[
                    NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
                return (CGDirectDisplayID(number.uint32Value), screen.localizedName)
            })

        let displays = DisplayInfo.onlineDisplays().map { id -> (CGDirectDisplayID, String, String, Bool) in
            let mode = CGDisplayCopyDisplayMode(id)
            var detail = mode.map { "\($0.width) × \($0.height)" } ?? "unknown"
            if let rate = mode?.refreshRate, rate > 0 { detail += " @ \(Int(rate.rounded())) Hz" }
            if CGDisplayIsInMirrorSet(id) != 0 { detail += " · mirrored" }
            return (id, screensByID[id] ?? DisplayInfo.fallbackName(of: id), detail, CGDisplayIsBuiltin(id) != 0)
        }

        return Snapshot(
            builtinIsOff: state.builtinIsOff,
            builtinIsDrawable: DisplayInfo.builtinIsDrawable(),
            externalCount: DisplayInfo.externalDisplays().count,
            apiAvailable: controller.isAPIAvailable,
            keepOffAcrossWake: state.keepOffAcrossWake,
            displays: displays)
    }

    // MARK: - The state machine

    private func reconcileNow(reason: String) {
        var state = store.load()
        let externals = controller.externalDisplays
        let drawable = controller.builtinIsDrawable

        // Learn what the panel looks like on its own. This is the reference we
        // use to repair the resolution after a monitor is unplugged, because the
        // snapshot taken while docked describes a different arrangement.
        if externals.isEmpty, drawable, !state.builtinIsOff,
           let id = controller.builtinDisplay, let fresh = DisplayInfo.snapshot(id),
           state.soloSnapshot?.ioDisplayModeID != fresh.ioDisplayModeID {
            state.soloSnapshot = fresh
            store.save(state)
            Log.shared.info("learned solo arrangement: \(fresh.summary)")
        }

        guard state.builtinIsOff else {
            notifyUI()
            return
        }

        // The case that matters most: the monitor is gone, so the panel has to
        // come back immediately or the machine has no screen at all.
        if externals.isEmpty {
            Log.shared.info("reconcile(\(reason)): no external displays left — restoring panel")
            performRestore(clearIntent: true)
            return
        }

        if drawable {
            // macOS switched the panel back on behind our back: sleep/wake, lid
            // movement, or a monitor replug.
            if !state.keepOffAcrossWake {
                Log.shared.info("reconcile(\(reason)): panel returned, keep-off disabled — accepting it")
                _ = store.mutate { $0.builtinIsOff = false }
                stopWatchdog()
                notifyUI()
                return
            }
            guard allowReapply() else {
                Log.shared.warn("reconcile(\(reason)): panel keeps coming back — giving up rather than flapping")
                _ = store.mutate { $0.builtinIsOff = false }
                stopWatchdog()
                notifyUI()
                return
            }
            Log.shared.info("reconcile(\(reason)): panel returned unexpectedly — turning it off again")
            performTurnOff(userInitiated: false)
            return
        }

        // Intent and reality agree: panel off, monitor present. Make sure the
        // failsafe is running — it will not be after an app restart.
        ensureWatchdogRunning()
        notifyUI()
    }

    private func allowReapply() -> Bool {
        let cutoff = Date().addingTimeInterval(-reapplyWindow)
        reapplyTimestamps.removeAll { $0 < cutoff }
        guard reapplyTimestamps.count < reapplyLimit else { return false }
        reapplyTimestamps.append(Date())
        return true
    }

    // MARK: - Actions that touch hardware

    private func performTurnOff(userInitiated: Bool) {
        do {
            let plan = try controller.planTurnOff()

            // Order is a safety property, not a style choice:
            //   1. write the intent to disk
            //   2. start the failsafe process
            //   3. only then disable the panel
            // A crash at any point after step 1 still gets the panel back.
            var state = store.load()
            state.builtinDisplayID = plan.builtinID
            state.offSnapshot = plan.snapshot
            state.builtinIsOff = true
            store.save(state)
            Log.shared.info("turning off: \(plan.snapshot.summary)")

            ensureWatchdogRunning()
            try controller.turnOff(builtinID: plan.builtinID)
        } catch {
            Log.shared.error("turn off failed: \(error.localizedDescription)")
            _ = store.mutate { $0.builtinIsOff = false }
            stopWatchdog()
            if userInitiated { reportUserError(error.localizedDescription) }
        }
        notifyUI()
    }

    private func performRestore(clearIntent: Bool, userInitiated: Bool = false) {
        let state = store.load()
        do {
            try controller.restoreBuiltin(cachedID: state.builtinDisplayID)
            let actions = controller.repairArrangement(
                offSnapshot: state.offSnapshot, soloSnapshot: state.soloSnapshot)
            for action in actions { Log.shared.info("repair: \(action)") }

            // Clear the intent only after the panel is verifiably back, then
            // disarm the watchdog last. Doing it the other way round would
            // remove the safety net while the screen was still dark.
            if clearIntent { _ = store.mutate { $0.builtinIsOff = false } }
            stopWatchdog()
        } catch {
            Log.shared.error("restore failed: \(error.localizedDescription)")
            // Deliberately leave the intent set and the watchdog armed.
            if userInitiated { reportUserError(error.localizedDescription) }
        }
        notifyUI()
    }

    // MARK: - Watchdog supervision

    private var watchdogURL: URL? {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let directory = executable.deletingLastPathComponent()
        for name in ["screenoff-watchdog", "ScreenOffWatchdog"] {
            let candidate = directory.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    private func ensureWatchdogRunning() {
        if let existing = watchdog, existing.isRunning { return }
        watchdog = nil
        guard let url = watchdogURL else {
            Log.shared.error("watchdog binary not found next to the app — running WITHOUT a crash failsafe")
            return
        }
        let process = Process()
        process.executableURL = url
        process.arguments = ["--parent", String(ProcessInfo.processInfo.processIdentifier)]
        do {
            try process.run()
            watchdog = process
            Log.shared.info("watchdog started pid=\(process.processIdentifier)")
        } catch {
            Log.shared.error("could not start watchdog: \(error.localizedDescription)")
        }
    }

    private func stopWatchdog() {
        guard let process = watchdog else { return }
        watchdog = nil
        guard process.isRunning else { return }
        process.terminate()
        Log.shared.info("watchdog stopped pid=\(process.processIdentifier)")
    }

    // MARK: - UI plumbing

    /// Tracks what the menu bar last showed, so a once-per-second reconcile does
    /// not rebuild the icon when nothing visible has changed.
    private var lastUISignature: String?

    private func notifyUI() {
        let state = store.load()
        let signature = [
            state.builtinIsOff ? "off" : "on",
            state.keepOffAcrossWake ? "keep" : "release",
            String(DisplayInfo.builtinIsDrawable()),
            DisplayInfo.onlineDisplays().map(String.init).joined(separator: ","),
        ].joined(separator: "|")
        guard signature != lastUISignature else { return }
        lastUISignature = signature
        DispatchQueue.main.async { self.onChange?() }
    }

    private func reportUserError(_ message: String) {
        DispatchQueue.main.async { self.onUserActionError?(message) }
    }
}
