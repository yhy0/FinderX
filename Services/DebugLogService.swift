import Foundation
import OSLog

/// Lightweight, zero-dependency file + OSLog debug logger gated by `AppSettings.shared.debugLoggingEnabled`.
enum DebugLog {
    private static let osLogger = Logger(subsystem: "com.local.FinderX", category: "Debug")
    private static let queue = DispatchQueue(label: "com.local.finderx.debuglog", qos: .utility)
    private static let maxLogFileBytes: UInt64 = 5 * 1024 * 1024

    static let logDirectoryURL: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        return base.appendingPathComponent("Logs/FinderX", isDirectory: true)
    }()

    static var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("finderx-debug.log")
    }

    static func info(_ category: String, _ message: String) {
        write(level: "INFO", category: category, message: message)
    }

    static func warn(_ category: String, _ message: String) {
        write(level: "WARN", category: category, message: message)
    }

    static func error(_ category: String, _ message: String) {
        write(level: "ERROR", category: category, message: message)
    }

    private static func write(level: String, category: String, message: String) {
        guard AppSettings.shared.debugLoggingEnabled else { return }

        switch level {
        case "ERROR":
            osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        case "WARN":
            osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
        default:
            osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        }

        let timestamp = ISO8601DateFormatter.string(
            from: Date(),
            timeZone: .current,
            formatOptions: [.withInternetDateTime, .withFractionalSeconds]
        )
        let line = "[\(timestamp)] [\(level)] [\(category)] \(message)\n"

        queue.async {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
                let url = logFileURL
                if let attrs = try? fm.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? UInt64,
                   size >= maxLogFileBytes {
                    let backup = logDirectoryURL.appendingPathComponent("finderx-debug.prev.log")
                    try? fm.removeItem(at: backup)
                    try? fm.moveItem(at: url, to: backup)
                }
                guard let data = line.data(using: .utf8) else { return }
                if fm.fileExists(atPath: url.path) {
                    let handle = try FileHandle(forWritingTo: url)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: url, options: .atomic)
                }
            } catch {
                // Best-effort logging only
            }
        }
    }
}
