import AppKit
import Darwin
import Foundation

private var crashLogFD: Int32 = -1

private let fatalSignalHandler: @convention(c) (Int32) -> Void = { signalNumber in
    let message = "FUtter crashed: fatal signal \(signalNumber)\n"
    if crashLogFD >= 0 {
        _ = message.withCString { pointer in
            write(crashLogFD, pointer, strlen(pointer))
        }
    }
    signal(signalNumber, SIG_DFL)
    _ = raise(signalNumber)
}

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
        guard !installed else { return }
        installed = true
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if let attributes = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue > 1_000_000 {
            try? fm.removeItem(at: fileURL)
        }
        crashLogFD = open(fileURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)

        NSSetUncaughtExceptionHandler { exception in
            let symbols = exception.callStackSymbols.joined(separator: "\n")
            FutterLog.write("Uncaught exception \(exception.name.rawValue): \(exception.reason ?? "unknown")\n\(symbols)")
        }
        for sig in [SIGABRT, SIGILL, SIGSEGV, SIGFPE, SIGBUS] {
            signal(sig, fatalSignalHandler)
        }
    }

    static func write(_ message: String, echo: Bool = false) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        if echo, let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: data)
        }
    }
}
