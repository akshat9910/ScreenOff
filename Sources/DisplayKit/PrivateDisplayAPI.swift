import CoreGraphics
import Foundation

/// The private symbol the on/off switch depends on.
///
/// `SLSConfigureDisplayEnabled` (SkyLight) and `CGSConfigureDisplayEnabled`
/// (CoreGraphics) resolve to the same implementation address, so either name
/// works. It stages an enable/disable change for one display inside a standard
/// CoreGraphics display-configuration transaction.
///
/// Verified on macOS 26 on Apple Silicon: disabling the built-in panel removes it
/// from `CGGetOnlineDisplayList` entirely, which is a real disconnect rather
/// than a black-but-still-rendering screen.
///
/// Because it is private and undocumented, a macOS update can remove it. Every
/// call site treats an unresolved symbol as a recoverable error, never a crash.
public enum PrivateDisplayAPI {
    public typealias ConfigureDisplayEnabled =
        @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError

    private static let libraryPaths = [
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
    ]
    private static let symbolNames = [
        "SLSConfigureDisplayEnabled",
        "CGSConfigureDisplayEnabled",
    ]

    public struct Resolved {
        public let symbolName: String
        public let libraryName: String
        public let call: ConfigureDisplayEnabled
    }

    public static let resolved: Resolved? = {
        for path in libraryPaths {
            guard let handle = dlopen(path, RTLD_LAZY) else { continue }
            for name in symbolNames {
                guard let symbol = dlsym(handle, name) else { continue }
                return Resolved(
                    symbolName: name,
                    libraryName: (path as NSString).lastPathComponent,
                    call: unsafeBitCast(symbol, to: ConfigureDisplayEnabled.self))
            }
        }
        return nil
    }()

    public static var isAvailable: Bool { resolved != nil }
}

/// Human-readable names for the `CGError` values these APIs actually return.
public func cgErrorName(_ raw: Int32) -> String {
    switch raw {
    case 0: return "success"
    case 1000: return "failure"
    case 1001: return "illegalArgument"
    case 1002: return "invalidConnection"
    case 1003: return "invalidContext"
    case 1004: return "cannotComplete"
    case 1006: return "notImplemented"
    case 1007: return "rangeCheck"
    case 1008: return "typeCheck"
    case 1010: return "invalidOperation"
    case 1011: return "noneAvailable"
    default: return "unknown(\(raw))"
    }
}
