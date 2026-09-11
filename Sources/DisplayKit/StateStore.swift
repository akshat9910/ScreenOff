import CoreGraphics
import Foundation

/// On-disk state, shared by all three processes.
///
/// The app writes this *before* it disables the panel, so the watchdog and the
/// rescue CLI can always find out which display ID to bring back — even after a
/// crash, and even though a disabled display disappears from every enumeration API.
public struct PersistedState: Codable {
    /// Cached ID of the built-in panel, captured while it was still enumerable.
    public var builtinDisplayID: CGDirectDisplayID?
    /// Our intent, not an observation: "the user asked for the panel to be off".
    public var builtinIsOff: Bool
    /// The built-in panel's exact configuration at the moment we turned it off.
    public var offSnapshot: DisplaySnapshot?
    /// The built-in panel's configuration when it was the *only* display.
    /// Learned during normal undocked use and used to repair the resolution if
    /// macOS restores the panel into the wrong mode after a monitor unplug.
    public var soloSnapshot: DisplaySnapshot?
    /// Re-apply "off" if macOS switches the panel back on after sleep/wake.
    public var keepOffAcrossWake: Bool
    public var updatedAt: Date

    public static let empty = PersistedState(
        builtinDisplayID: nil, builtinIsOff: false, offSnapshot: nil,
        soloSnapshot: nil, keepOffAcrossWake: true, updatedAt: Date())
}

public final class StateStore {
    public static let shared = StateStore()

    public static var directoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ScreenOff")
    }
    public static var fileURL: URL { directoryURL.appendingPathComponent("state.json") }

    private let queue = DispatchQueue(label: "screenoff.state")

    private init() {
        try? FileManager.default.createDirectory(
            at: StateStore.directoryURL, withIntermediateDirectories: true)
    }

    public func load() -> PersistedState {
        queue.sync {
            guard let data = try? Data(contentsOf: StateStore.fileURL),
                  let state = try? JSONDecoder().decode(PersistedState.self, from: data)
            else { return .empty }
            return state
        }
    }

    /// Writes synchronously and atomically. Callers depend on the file being on
    /// disk before the display is touched, so this must not be made async.
    public func save(_ state: PersistedState) {
        queue.sync {
            var copy = state
            copy.updatedAt = Date()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(copy) else { return }
            try? data.write(to: StateStore.fileURL, options: .atomic)
        }
    }

    public func mutate(_ body: (inout PersistedState) -> Void) -> PersistedState {
        var state = load()
        body(&state)
        save(state)
        return state
    }
}
