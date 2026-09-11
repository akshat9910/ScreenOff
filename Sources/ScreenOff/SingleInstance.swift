import AppKit
import DisplayKit
import Foundation

/// Stops a second copy of the app from adding a second menu bar icon.
///
/// This uses an advisory file lock rather than checking for a running app with
/// the same bundle identifier, because two copies of the bundle at different
/// paths — say `build/ScreenOff.app` and `/Applications/ScreenOff.app` — are
/// separate apps as far as LaunchServices is concerned. It will start both, and
/// a bundle-identifier check on its own does not reliably stop that.
///
/// A `flock` is released by the kernel when the process dies, so a crashed
/// instance never leaves a stale lock behind.
enum SingleInstance {
    /// Held open for the lifetime of the process. Closing it drops the lock.
    private static var lockDescriptor: Int32 = -1

    static var lockURL: URL {
        StateStore.directoryURL.appendingPathComponent("instance.lock")
    }

    /// True if this process is now the one and only instance.
    static func claim() -> Bool {
        try? FileManager.default.createDirectory(
            at: StateStore.directoryURL, withIntermediateDirectories: true)

        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        // If the lock file itself is unusable, running is the lesser evil:
        // refusing to start would leave the user with no way to restore the panel.
        guard descriptor >= 0 else { return true }

        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            close(descriptor)
            return false
        }

        lockDescriptor = descriptor
        ftruncate(descriptor, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(descriptor, $0, strlen($0)) }
        return true
    }

    /// PID recorded by whichever instance holds the lock, for diagnostics.
    static func holderPID() -> pid_t? {
        guard let text = try? String(contentsOf: lockURL, encoding: .utf8) else { return nil }
        return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
