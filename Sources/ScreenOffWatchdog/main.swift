import CoreGraphics
import DisplayKit
import Foundation

// Crash failsafe. The app starts one of these before it disables the built-in
// panel, and stops it only after the panel is verifiably back on.
//
// It re-enables the panel when either of two things happens:
//   1. the parent app dies while the panel is still off, or
//   2. the last real external display goes away and the app has not reacted.
//
// Being a separate process is the whole point: a SIGKILL'd app cannot run its
// own cleanup, but this survives to do it.

setvbuf(stdout, nil, _IONBF, 0)

private let store = StateStore.shared
private let controller = DisplayController.shared
private let finishLock = NSLock()
private var finished = false
private var parentPID: pid_t = 0
private var externalsMissingSince: Date?

/// Restores the panel and exits. Safe to call from several triggers at once.
private func rescue(_ reason: String) {
    finishLock.lock()
    if finished { finishLock.unlock(); return }
    finished = true
    finishLock.unlock()

    let state = store.load()
    guard state.builtinIsOff else {
        Log.shared.info("watchdog: \(reason), but state says the panel is not off — exiting quietly")
        exit(0)
    }
    Log.shared.warn("watchdog: \(reason) — RESCUING built-in display")
    do {
        try controller.restoreBuiltin(cachedID: state.builtinDisplayID)
        let actions = controller.repairArrangement(
            offSnapshot: state.offSnapshot, soloSnapshot: state.soloSnapshot)
        actions.forEach { Log.shared.info("watchdog repair: \($0)") }
        _ = store.mutate { $0.builtinIsOff = false }
        Log.shared.info("watchdog: rescue complete")
        exit(0)
    } catch {
        Log.shared.error("watchdog: rescue FAILED: \(error.localizedDescription)")
        exit(1)
    }
}

/// One evaluation of "does the panel need saving right now?".
private func evaluate(_ reason: String) {
    let state = store.load()
    guard state.builtinIsOff else {
        Log.shared.info("watchdog: app turned the panel back on — exiting (\(reason))")
        exit(0)
    }
    if kill(parentPID, 0) != 0, errno == ESRCH {
        rescue("parent app vanished")
        return
    }
    // Phantom displays are filtered out by DisplayInfo, so "empty" really means
    // there is no screen other than the built-in panel we switched off.
    if controller.externalDisplays.isEmpty {
        let since = externalsMissingSince ?? Date()
        externalsMissingSince = since
        // A moment of grace: the app should normally win this race, and a
        // double restore is wasteful.
        if Date().timeIntervalSince(since) >= 1.0 {
            rescue("no real external displays left and the panel is still off")
        }
    } else {
        externalsMissingSince = nil
    }
}

/// CoreGraphics callback. Registering it also keeps this process's display
/// cache fresh, which a polling-only process does not get.
private func displayChanged(display: CGDirectDisplayID,
                            flags: CGDisplayChangeSummaryFlags,
                            userInfo: UnsafeMutableRawPointer?) {
    if flags.contains(.beginConfigurationFlag) { return }
    DispatchQueue.main.async { evaluate("display reconfigured") }
}

// MARK: - Setup

var arguments = Array(CommandLine.arguments.dropFirst())
while let flag = arguments.first {
    arguments.removeFirst()
    if flag == "--parent", let value = arguments.first, let pid = pid_t(value) {
        parentPID = pid
        arguments.removeFirst()
    }
}

guard parentPID > 0 else {
    Log.shared.error("watchdog: --parent <pid> is required")
    exit(2)
}

Log.shared.info("watchdog: started pid=\(getpid()) watching parent=\(parentPID)")

// A SIGTERM means the app is doing an orderly restore itself, so step aside.
for sig in [SIGTERM, SIGINT] { signal(sig, SIG_IGN) }
let signalSources = [SIGTERM, SIGINT].map { sig -> DispatchSourceSignal in
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        Log.shared.info("watchdog: asked to stand down (signal \(sig)) — exiting without action")
        exit(0)
    }
    source.resume()
    return source
}

// Instant notification when the parent dies, rather than polling for it.
let parentSource = DispatchSource.makeProcessSource(
    identifier: parentPID, eventMask: .exit, queue: .main)
parentSource.setEventHandler { rescue("parent app exited") }
parentSource.resume()

CGDisplayRegisterReconfigurationCallback(displayChanged, nil)

let poll = DispatchSource.makeTimerSource(queue: .main)
poll.schedule(deadline: .now() + 1.0, repeating: 1.0)
poll.setEventHandler { evaluate("poll") }
poll.resume()

_ = signalSources

// CFRunLoopRun, not dispatchMain: CoreGraphics invalidates its cached display
// list from a run loop source. Without a run loop this process would keep
// reading a stale display list and never notice the monitor going away.
CFRunLoopRun()
