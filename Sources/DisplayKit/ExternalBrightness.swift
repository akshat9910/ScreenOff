import Foundation
import IOKit

/// The private IOKit functions that reach a monitor's control channel.
///
/// DisplayPort and HDMI carry a small I2C bus next to the picture. On Apple
/// Silicon the only way onto that bus is `IOAVService`, which is private and
/// undocumented, so a macOS update can remove it. As with `PrivateDisplayAPI`,
/// an unresolved symbol is an ordinary outcome and never a crash.
public enum PrivateI2CAPI {
    typealias CreateWithService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    struct Resolved {
        let create: CreateWithService
        let read: Transfer
        let write: Transfer
    }

    static let resolved: Resolved? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let create = dlsym(handle, "IOAVServiceCreateWithService"),
              let read = dlsym(handle, "IOAVServiceReadI2C"),
              let write = dlsym(handle, "IOAVServiceWriteI2C") else { return nil }
        return Resolved(create: unsafeBitCast(create, to: CreateWithService.self),
                        read: unsafeBitCast(read, to: Transfer.self),
                        write: unsafeBitCast(write, to: Transfer.self))
    }()

    public static var isAvailable: Bool { resolved != nil }
}

/// What one external monitor answered when asked for its brightness.
public struct MonitorBrightness: Equatable {
    public let current: Int
    /// The monitor's own scale. Usually 100, but the standard allows anything.
    public let maximum: Int

    public var fraction: Double { Double(current) / Double(maximum) }
}

/// Backlight brightness of external monitors, over DDC/CI.
///
/// macOS can only drive the backlight of Apple's own displays. Any other
/// monitor has to be asked directly, with the VESA MCCS commands "Get VCP
/// Feature" and "Set VCP Feature". This is the same setting the buttons on the
/// monitor change, so the monitor remembers it and nothing is stored here.
///
/// Written from the published standard; only the two messages the app needs.
///
/// Nothing in this file touches display configuration, and nothing in the
/// on/off state machine depends on it. If it stops working the worst outcome
/// is a brightness slider that is not shown.
///
/// Every method blocks for tens of milliseconds per monitor, so call them off
/// the main thread. Calls are serialized internally.
public final class ExternalBrightness {
    public static let shared = ExternalBrightness()
    private init() {}

    private let lock = NSLock()
    /// The monitors that answered the last `read`, in the order they were found.
    private var monitors: [(service: CFTypeRef, maximum: Int)] = []

    public var isAPIAvailable: Bool { PrivateI2CAPI.isAvailable }

    // MARK: - Public operations

    /// Looks for external monitors again and asks each one for its brightness.
    /// A monitor that does not answer is left out. Docks and adapters that do
    /// not pass DDC through look exactly like that.
    public func read() -> [MonitorBrightness] {
        lock.lock()
        defer { lock.unlock() }

        var found: [(service: CFTypeRef, maximum: Int)] = []
        var readings: [MonitorBrightness] = []
        for service in externalServices() {
            guard let reading = getBrightness(service) else { continue }
            found.append((service, reading.maximum))
            readings.append(reading)
        }
        monitors = found
        return readings
    }

    /// Sets every monitor that answered the last `read` to `fraction` (0...1) of
    /// its own maximum. Returns how many accepted the command.
    public func set(fraction: Double) -> Int {
        lock.lock()
        defer { lock.unlock() }

        let clamped = min(max(fraction, 0), 1)
        return monitors.filter { monitor in
            setBrightness(monitor.service, value: Int((clamped * Double(monitor.maximum)).rounded()))
        }.count
    }

    // MARK: - Finding the monitors

    /// One `DCPAVServiceProxy` exists per display output. The one for the
    /// built-in panel is marked "Embedded" and does not speak DDC.
    private func externalServices() -> [CFTypeRef] {
        guard let api = PrivateI2CAPI.resolved else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceNameMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var services: [CFTypeRef] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(
                entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard location == "External",
                  let service = api.create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            services.append(service)
        }
        return services
    }

    // MARK: - The two DDC/CI messages

    /// The monitor's address on the I2C bus.
    private let monitorAddress: UInt32 = 0x37
    /// The byte every message from the computer starts with.
    private let hostAddress: UInt32 = 0x51
    /// VCP feature code for luminance, which is the backlight.
    private let brightnessCode: UInt8 = 0x10
    private let attempts = 3

    /// Every message ends with the XOR of all bytes on the wire, including the
    /// two address bytes that `IOAVService` adds for us.
    private func checksum(_ bytes: ArraySlice<UInt8>, seed: UInt8) -> UInt8 {
        bytes.reduce(seed, ^)
    }

    private func getBrightness(_ service: CFTypeRef) -> MonitorBrightness? {
        guard let api = PrivateI2CAPI.resolved else { return nil }
        // Get VCP Feature: two bytes follow (0x80 | 2), opcode 0x01, feature code.
        var request: [UInt8] = [0x82, 0x01, brightnessCode]
        request.append(checksum(request[...], seed: 0x6E ^ 0x51))

        for attempt in 1...attempts {
            if attempt > 1 { usleep(40_000) }
            guard api.write(service, monitorAddress, hostAddress, &request, UInt32(request.count))
                == kIOReturnSuccess else { continue }
            // The standard gives the monitor 40 ms to prepare its reply.
            usleep(40_000)

            // Reply: source, length, opcode 0x02, result, feature code, type,
            // maximum (2 bytes), current (2 bytes), checksum.
            var reply = [UInt8](repeating: 0, count: 11)
            guard api.read(service, monitorAddress, hostAddress, &reply, UInt32(reply.count))
                    == kIOReturnSuccess,
                  reply[10] == checksum(reply[0..<10], seed: 0x50),
                  reply[2] == 0x02, reply[4] == brightnessCode else { continue }

            // A non-zero result means "I do not have that feature". Retrying
            // will not change the monitor's mind.
            guard reply[3] == 0 else { return nil }
            let maximum = Int(reply[6]) << 8 | Int(reply[7])
            let current = Int(reply[8]) << 8 | Int(reply[9])
            guard maximum > 0 else { return nil }
            return MonitorBrightness(current: min(current, maximum), maximum: maximum)
        }
        return nil
    }

    private func setBrightness(_ service: CFTypeRef, value: Int) -> Bool {
        guard let api = PrivateI2CAPI.resolved else { return false }
        // Set VCP Feature: four bytes follow (0x80 | 4), opcode 0x03, feature
        // code, then the new value as two bytes.
        var request: [UInt8] = [0x84, 0x03, brightnessCode, UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        request.append(checksum(request[...], seed: 0x6E ^ 0x51))

        for _ in 1...attempts {
            let status = api.write(service, monitorAddress, hostAddress, &request, UInt32(request.count))
            // The standard asks for 50 ms of quiet before the next message.
            usleep(50_000)
            if status == kIOReturnSuccess { return true }
        }
        return false
    }
}
