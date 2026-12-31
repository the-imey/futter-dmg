import AppKit
import Foundation

enum FutterLog {
    private static let lock = NSLock()
    private static let formatter = ISO8601DateFormatter()
    private static var installed = false

    static let directoryURL: URL = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Logs/FUtter", isDirectory: true)
    }()

    static var fileURL: URL {
        directoryURL.appendingPathComponent("futter.log")
    }

    static func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else { return }
        installed = true
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if let attributes = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue > 1_000_000 {
            let old = directoryURL.appendingPathComponent("futter.previous.log")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: fileURL, to: old)
        }
    }

    static func write(_ message: String, echo: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(formatter.string(from: Date())) \(message)\n"
        if echo, let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: data)
        }
    }

    /// Recent app log plus the newest macOS crash report. Kept deliberately
    /// small so it can be pasted into a bug report from the menu bar.
    static func diagnosticsText() -> String {
        var parts: [String] = []
        lock.lock()
        let logText = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        lock.unlock()
        let logLines = logText.split(separator: "\n", omittingEmptySubsequences: false).suffix(300)
        parts.append("FUtter diagnostics\n\nLast log:\n" + logLines.joined(separator: "\n"))

        let reports = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(
            at: reports,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) {
            let latest = files
                .filter { $0.lastPathComponent.hasPrefix("FUtter") && $0.pathExtension == "ips" }
                .sorted { lhs, rhs in
                    let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return left > right
                }
                .first
            if let latest, let crash = try? String(contentsOf: latest, encoding: .utf8) {
                parts.append("\nLatest crash report: \(latest.lastPathComponent)\n" + crash.suffix(6000))
            } else {
                parts.append("\nNo FUtter crash report was found in DiagnosticReports.")
            }
        }
        return parts.joined(separator: "\n")
    }

    static func copyDiagnostics() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(diagnosticsText(), forType: .string)
    }
}
