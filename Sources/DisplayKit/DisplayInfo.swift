import CoreGraphics
import Foundation

/// Everything we need to put one display back exactly the way we found it.
public struct DisplaySnapshot: Codable, Equatable {
    public var displayID: CGDirectDisplayID
    public var ioDisplayModeID: Int32
    public var logicalWidth: Int
    public var logicalHeight: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var refreshRate: Double
    public var originX: Int
    public var originY: Int
    /// 0 (`kCGNullDirectDisplay`) means "was not mirroring anything".
    public var mirrorMaster: CGDirectDisplayID
    public var wasMain: Bool
    public var capturedAt: Date

    public var summary: String {
        "\(logicalWidth)x\(logicalHeight)@\(Int(refreshRate))Hz backing=\(pixelWidth)x\(pixelHeight) "
        + "mode=\(ioDisplayModeID) origin=(\(originX),\(originY)) mirrorMaster=\(mirrorMaster)"
    }
}

public enum DisplayInfo {
    /// Every connected display, including ones we have disabled. Note that a
    /// display disabled via `SLSConfigureDisplayEnabled` drops out of this list
    /// too, which is why the built-in display ID must be cached before we
    /// disable it.
    public static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    public static func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    public static func builtinDisplay() -> CGDirectDisplayID? {
        onlineDisplays().first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// Real external monitors, with phantoms filtered out.
    ///
    /// This filter is load-bearing. Without it, unplugging the last monitor while
    /// the built-in panel is off leaves the machine with no usable screen: macOS
    /// invents a phantom display, the "is a monitor still attached?" check says
    /// yes, and the panel never comes back.
    public static func externalDisplays() -> [CGDirectDisplayID] {
        onlineDisplays().filter { CGDisplayIsBuiltin($0) == 0 && !isPhantom($0) }
    }

    public static func phantomDisplays() -> [CGDirectDisplayID] {
        onlineDisplays().filter { isPhantom($0) }
    }

    /// ASCII "unkn" — Apple's `kDisplayVendorIDUnknown`.
    private static let phantomVendor: UInt32 = 0x756E_6B6E
    /// ASCII "virt".
    private static let phantomModel: UInt32 = 0x7669_7274

    /// True for the synthetic display WindowServer conjures when no real display
    /// is attached, so that the desktop still has somewhere to exist.
    ///
    /// Measured on macOS 26 on Apple Silicon with every display disabled. The
    /// phantom reported vendor "unkn", model "virt", serial 0, unit number 0 and
    /// exactly one display mode, while the real monitor reported its maker's
    /// vendor ID, a real serial, and dozens of modes. Its *physical size* looked
    /// plausible (677 x 381 mm), so size is deliberately not part of the test.
    public static func isPhantom(_ id: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsBuiltin(id) == 0 else { return false }
        if CGDisplayVendorNumber(id) == phantomVendor, CGDisplayModelNumber(id) == phantomModel {
            return true
        }
        // Defensive second test, in case a future macOS changes those markers.
        // The cheap identity checks come first on purpose: this runs on every
        // reconcile tick, and copying a real monitor's mode list (dozens of
        // modes on the one used for testing) once a second would be pure waste.
        guard CGDisplaySerialNumber(id) == 0, CGDisplayUnitNumber(id) == 0 else { return false }
        let modeCount = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode])?.count ?? 0
        return modeCount <= 1
    }

    /// True when macOS will actually draw to the built-in panel.
    ///
    /// A mirror slave reports `CGDisplayIsActive == false` and is missing from
    /// the active list even though the panel is lit, so mirroring has to be
    /// checked separately or we would mistake a working screen for a dead one.
    public static func builtinIsDrawable() -> Bool {
        guard let id = builtinDisplay() else { return false }
        return CGDisplayIsActive(id) != 0 || CGDisplayIsInMirrorSet(id) != 0
    }

    /// Fallback name. DisplayKit deliberately does not link AppKit, so the app
    /// layer replaces this with the real `NSScreen.localizedName` when it can.
    public static func fallbackName(of id: CGDirectDisplayID) -> String {
        CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)"
    }

    public static func snapshot(_ id: CGDirectDisplayID) -> DisplaySnapshot? {
        guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let bounds = CGDisplayBounds(id)
        return DisplaySnapshot(
            displayID: id,
            ioDisplayModeID: mode.ioDisplayModeID,
            logicalWidth: mode.width,
            logicalHeight: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRate: mode.refreshRate,
            originX: Int(bounds.origin.x),
            originY: Int(bounds.origin.y),
            mirrorMaster: CGDisplayIsInMirrorSet(id) != 0 ? CGDisplayMirrorsDisplay(id) : kCGNullDirectDisplay,
            wasMain: CGDisplayIsMain(id) != 0,
            capturedAt: Date())
    }

    public static func describe(_ id: CGDirectDisplayID) -> String {
        let bounds = CGDisplayBounds(id)
        let mode = CGDisplayCopyDisplayMode(id)
        let modeText = mode.map {
            "\($0.width)x\($0.height)@\(Int($0.refreshRate))Hz backing=\($0.pixelWidth)x\($0.pixelHeight) mode=\($0.ioDisplayModeID)"
        } ?? "no-mode"
        let flags = [
            CGDisplayIsBuiltin(id) != 0 ? "builtin" : (isPhantom(id) ? "PHANTOM" : "external"),
            CGDisplayIsActive(id) != 0 ? "active" : "inactive",
            CGDisplayIsAsleep(id) != 0 ? "asleep" : "awake",
            CGDisplayIsMain(id) != 0 ? "main" : "-",
            CGDisplayIsInMirrorSet(id) != 0 ? "mirrorOf=\(CGDisplayMirrorsDisplay(id))" : "unmirrored",
        ].joined(separator: " ")
        return "id=\(id) \(flags) origin=(\(Int(bounds.origin.x)),\(Int(bounds.origin.y))) \(modeText)"
    }

    public static func stateSummary() -> String {
        let online = onlineDisplays()
        let active = Set(activeDisplays())
        let rows = online.map { "    \(active.contains($0) ? "*" : " ") \(describe($0))" }
        let header = "online=\(online.count) active=\(active.count) "
            + "realExternals=\(externalDisplays().count) phantoms=\(phantomDisplays().count)"
        return ([header] + rows).joined(separator: "\n")
    }

    /// All modes for a display, including the HiDPI duplicates that macOS hides
    /// from `CGDisplayCopyAllDisplayModes` by default.
    public static func allModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = ["ShowDuplicateLowResolutionModes" as CFString: kCFBooleanTrue!] as CFDictionary
        guard let modes = CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] else { return [] }
        return modes
    }

    public static func mode(_ id: CGDirectDisplayID, matchingIODisplayModeID target: Int32) -> CGDisplayMode? {
        allModes(id).first { $0.ioDisplayModeID == target }
    }
}
