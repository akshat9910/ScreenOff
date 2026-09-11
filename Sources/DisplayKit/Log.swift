import Foundation
import os

/// Appends to `~/Library/Logs/ScreenOff.log` and to the unified system log.
///
/// All three processes (app, watchdog, rescue CLI) write to the same file and
/// tag their lines, so a single tail shows the whole story of a failure.
public final class Log {
    public static let shared = Log()

    private let queue = DispatchQueue(label: "screenoff.log")
    private let logger = Logger(subsystem: "io.github.akshat9910.screenoff", category: "display")
    private let tag: String
    private let fileURL: URL
    private let maxBytes = 1_000_000

    public static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ScreenOff.log")
    }

    private init() {
        tag = ProcessInfo.processInfo.processName
        fileURL = Log.fileURL
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    public func info(_ message: String) { write("INFO", message); logger.info("\(message, privacy: .public)") }
    public func warn(_ message: String) { write("WARN", message); logger.warning("\(message, privacy: .public)") }
    public func error(_ message: String) { write("ERROR", message); logger.error("\(message, privacy: .public)") }

    private func write(_ level: String, _ message: String) {
        let stamp = Log.formatter.string(from: Date())
        let line = "\(stamp) [\(tag)] \(level) \(message)\n"
        queue.async { [self] in
            rotateIfNeeded()
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    private func rotateIfNeeded() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        guard let size = attrs?[.size] as? Int, size > maxBytes else { return }
        let old = fileURL.deletingLastPathComponent().appendingPathComponent("ScreenOff.log.1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: fileURL, to: old)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
}
