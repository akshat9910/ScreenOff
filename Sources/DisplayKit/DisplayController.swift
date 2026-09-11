import CoreGraphics
import Foundation

public enum DisplayControlError: LocalizedError {
    case privateAPIUnavailable
    case builtinNotFound
    case noExternalDisplay
    case snapshotFailed
    case transactionFailed(step: String, code: Int32)
    case couldNotRestore(triedIDs: [CGDirectDisplayID])

    public var errorDescription: String? {
        switch self {
        case .privateAPIUnavailable:
            return "This macOS version no longer exposes the display-control API this app needs."
        case .builtinNotFound:
            return "No built-in display found."
        case .noExternalDisplay:
            return "Connect an external display first — otherwise you would have no screen at all."
        case .snapshotFailed:
            return "Could not read the built-in display's current mode."
        case .transactionFailed(let step, let code):
            return "Display configuration failed at \(step): \(cgErrorName(code))."
        case .couldNotRestore(let ids):
            return "Could not switch the built-in display back on (tried IDs \(ids))."
        }
    }
}

/// All display mutations funnel through here.
///
/// Every method is synchronous and blocks while WindowServer settles, so call
/// them off the main thread — except during an emergency restore, where
/// blocking is the point.
public final class DisplayController {
    public static let shared = DisplayController()
    private init() {}

    /// `.forSession` is a deliberate safety choice. A session-scoped change is
    /// discarded when the login session ends, so logging out or rebooting always
    /// gives the panel back. `.permanently` would survive a reboot and could
    /// leave the machine with no usable screen.
    private let scope: CGConfigureOption = .forSession

    // MARK: - Reading

    public var isAPIAvailable: Bool { PrivateDisplayAPI.isAvailable }
    public var externalDisplays: [CGDirectDisplayID] { DisplayInfo.externalDisplays() }
    public var builtinDisplay: CGDirectDisplayID? { DisplayInfo.builtinDisplay() }
    public var builtinIsDrawable: Bool { DisplayInfo.builtinIsDrawable() }

    // MARK: - Core transaction

    /// Stages exactly one enable/disable change and commits it.
    ///
    /// One change per transaction is mandatory. A transaction that contains a
    /// no-op change (enabling an already-enabled display) is rejected wholesale
    /// with `illegalArgument`, which would silently discard the change we
    /// actually cared about.
    private func apply(_ id: CGDirectDisplayID, enabled: Bool) throws {
        guard let api = PrivateDisplayAPI.resolved else { throw DisplayControlError.privateAPIUnavailable }

        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success else {
            throw DisplayControlError.transactionFailed(step: "begin", code: begin.rawValue)
        }
        let staged = api.call(config, id, enabled)
        guard staged == .success else {
            CGCancelDisplayConfiguration(config)
            throw DisplayControlError.transactionFailed(step: "stage", code: staged.rawValue)
        }
        let committed = CGCompleteDisplayConfiguration(config, scope)
        guard committed == .success else {
            throw DisplayControlError.transactionFailed(step: "commit", code: committed.rawValue)
        }
    }

    /// Blocks until `condition` holds or `timeout` elapses. Returns whether it held.
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(100_000)  // 100 ms
        }
        return condition()
    }

    // MARK: - Turning the panel off

    /// Validates preconditions and returns what the caller must persist before
    /// the panel is touched.
    public func planTurnOff() throws -> (builtinID: CGDirectDisplayID, snapshot: DisplaySnapshot) {
        guard PrivateDisplayAPI.isAvailable else { throw DisplayControlError.privateAPIUnavailable }
        guard let builtin = DisplayInfo.builtinDisplay() else { throw DisplayControlError.builtinNotFound }
        guard !DisplayInfo.externalDisplays().isEmpty else { throw DisplayControlError.noExternalDisplay }
        guard let snapshot = DisplayInfo.snapshot(builtin) else { throw DisplayControlError.snapshotFailed }
        return (builtin, snapshot)
    }

    /// Disconnects the built-in panel. Call only after the caller has persisted
    /// state and started the watchdog.
    public func turnOff(builtinID: CGDirectDisplayID) throws {
        Log.shared.info("turnOff: disabling builtin id=\(builtinID) scope=forSession")
        try apply(builtinID, enabled: false)
        let gone = waitUntil(timeout: 4.0) { !DisplayInfo.builtinIsDrawable() }
        Log.shared.info("turnOff: panel gone=\(gone)\n\(DisplayInfo.stateSummary())")
    }

    // MARK: - Turning the panel back on

    /// Brings the built-in panel back, trying every recovery route we have.
    ///
    /// `cachedID` comes from `PersistedState` and is the route that actually
    /// works, because a disabled display is absent from every enumeration API.
    @discardableResult
    public func restoreBuiltin(cachedID: CGDirectDisplayID?) throws -> CGDirectDisplayID {
        if DisplayInfo.builtinIsDrawable(), let id = DisplayInfo.builtinDisplay() {
            Log.shared.info("restoreBuiltin: already drawable id=\(id)")
            return id
        }

        var candidates: [CGDirectDisplayID] = []
        if let cachedID { candidates.append(cachedID) }
        if let live = DisplayInfo.builtinDisplay(), !candidates.contains(live) { candidates.append(live) }
        // Last resort sweep. Built-in panels are ID 1 on Apple Silicon, but a
        // stale cache should not be the difference between a working screen
        // and a dark one.
        for guess: CGDirectDisplayID in 1...8 where !candidates.contains(guess) { candidates.append(guess) }

        let alreadyOnline = Set(DisplayInfo.onlineDisplays())

        for candidate in candidates {
            // Skip displays that are already on: that change is a no-op and the
            // whole transaction would be rejected.
            if alreadyOnline.contains(candidate), CGDisplayIsActive(candidate) != 0 { continue }
            do {
                try apply(candidate, enabled: true)
            } catch {
                Log.shared.warn("restoreBuiltin: id=\(candidate) failed: \(error.localizedDescription)")
                continue
            }
            if waitUntil(timeout: 3.0, { DisplayInfo.builtinIsDrawable() }),
               let restored = DisplayInfo.builtinDisplay() {
                Log.shared.info("restoreBuiltin: recovered via id=\(candidate) -> builtin id=\(restored)")
                return restored
            }
            // We turned on something that was not the built-in panel. Undo it so
            // the sweep does not leave a stranger's display switched on.
            if CGDisplayIsBuiltin(candidate) == 0, DisplayInfo.onlineDisplays().contains(candidate),
               !alreadyOnline.contains(candidate) {
                Log.shared.warn("restoreBuiltin: id=\(candidate) was not the built-in panel, undoing")
                try? apply(candidate, enabled: false)
            }
        }

        // Public fallback: ask CoreGraphics to re-apply the stored permanent
        // configuration, which hot-replugs displays.
        Log.shared.warn("restoreBuiltin: falling back to CGRestorePermanentDisplayConfiguration()")
        CGRestorePermanentDisplayConfiguration()
        if waitUntil(timeout: 4.0, { DisplayInfo.builtinIsDrawable() }),
           let restored = DisplayInfo.builtinDisplay() {
            Log.shared.info("restoreBuiltin: recovered via CGRestorePermanentDisplayConfiguration")
            return restored
        }

        Log.shared.error("restoreBuiltin: EXHAUSTED\n\(DisplayInfo.stateSummary())")
        throw DisplayControlError.couldNotRestore(triedIDs: candidates)
    }

    // MARK: - Putting the arrangement back the way it was

    /// Repairs mode and mirroring after a restore, so reconnecting feels like
    /// nothing ever happened.
    ///
    /// Two different targets depending on what is connected:
    ///  - externals still present -> the snapshot we took when turning off
    ///  - built-in alone          -> the learned "solo" snapshot, because the
    ///    off-snapshot describes a docked arrangement and would be wrong here.
    @discardableResult
    public func repairArrangement(offSnapshot: DisplaySnapshot?,
                                  soloSnapshot: DisplaySnapshot?) -> [String] {
        var actions: [String] = []
        guard let builtin = DisplayInfo.builtinDisplay() else { return ["no builtin to repair"] }

        // Wait for WindowServer to finish bringing the panel up. Immediately
        // after a restore, CGDisplayCopyDisplayMode still returns nil, and
        // comparing against that would make us "repair" a mode that is simply
        // not published yet.
        if !waitUntil(timeout: 3.0, { CGDisplayCopyDisplayMode(builtin) != nil }) {
            actions.append("panel published no display mode within 3s; skipping repair")
            return actions
        }

        let externals = DisplayInfo.externalDisplays()
        let target = externals.isEmpty ? soloSnapshot : offSnapshot
        guard let target else {
            actions.append("no reference snapshot for this arrangement; leaving macOS's choice")
            actions.append("current: \(DisplayInfo.describe(builtin))")
            return actions
        }

        // Mirroring, but only when the master it referred to is still attached.
        let wantsMirror = target.mirrorMaster != kCGNullDirectDisplay
            && DisplayInfo.onlineDisplays().contains(target.mirrorMaster)
        let isMirrored = CGDisplayIsInMirrorSet(builtin) != 0
        if wantsMirror != isMirrored {
            let master = wantsMirror ? target.mirrorMaster : kCGNullDirectDisplay
            var config: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&config) == .success {
                let staged = CGConfigureDisplayMirrorOfDisplay(config, builtin, master)
                let done = CGCompleteDisplayConfiguration(config, scope)
                actions.append("mirror -> \(master): stage=\(cgErrorName(staged.rawValue)) commit=\(cgErrorName(done.rawValue))")
                _ = waitUntil(timeout: 2.0) { (CGDisplayIsInMirrorSet(builtin) != 0) == wantsMirror }
            }
        }

        // Resolution and refresh rate.
        let current = CGDisplayCopyDisplayMode(builtin)
        if current?.ioDisplayModeID != target.ioDisplayModeID {
            if let wanted = DisplayInfo.mode(builtin, matchingIODisplayModeID: target.ioDisplayModeID) {
                var config: CGDisplayConfigRef?
                if CGBeginDisplayConfiguration(&config) == .success {
                    let staged = CGConfigureDisplayWithDisplayMode(config, builtin, wanted, nil)
                    let done = CGCompleteDisplayConfiguration(config, scope)
                    actions.append("mode \(current?.ioDisplayModeID ?? -1) -> \(target.ioDisplayModeID): "
                                 + "stage=\(cgErrorName(staged.rawValue)) commit=\(cgErrorName(done.rawValue))")
                }
            } else {
                actions.append("wanted mode \(target.ioDisplayModeID) not offered by the panel; left as-is")
            }
        } else {
            actions.append("mode already correct (\(target.ioDisplayModeID))")
        }

        actions.append("final: \(DisplayInfo.describe(builtin))")
        return actions
    }
}
