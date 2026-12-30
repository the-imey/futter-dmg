import AppKit
import Darwin
import Foundation

/// When FUtter is opened from Downloads, a mounted DMG or a translocated path,
/// copy the app into /Applications (or ~/Applications) and relaunch it there.
/// That gives macOS a stable bundle location for permissions and login item.
enum SelfInstaller {
    static func runIfNeeded(arguments: [String]) -> Bool {
        guard !arguments.contains("--no-self-install") else { return false }
        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let bundlePath = bundleURL.path
        guard bundlePath.hasSuffix(".app") else { return false }

        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true).standardizedFileURL
        let userApplications = home.appendingPathComponent("Applications", isDirectory: true).standardizedFileURL
        if bundlePath.hasPrefix(applications.path + "/") || bundlePath.hasPrefix(userApplications.path + "/") {
            return false
        }

        FutterLog.write("self-install: running outside Applications from \(bundlePath)")

        // Stop other copies first so replacing the installed app does not leave
        // two menu-bar instances running.
        let bundleID = Bundle.main.bundleIdentifier ?? "com.the-imey.futter"
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        where app.processIdentifier != getpid() {
            app.terminate()
        }

        let candidates = [applications, userApplications]
        var installedURL: URL?
        for directory in candidates {
            guard isWritableDirectory(directory) || directory == userApplications else { continue }
            let destination = directory.appendingPathComponent("FUtter.app", isDirectory: true)
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.copyItem(at: bundleURL, to: destination)
                clearQuarantine(at: destination)
                installedURL = destination
                break
            } catch {
                FutterLog.write("self-install: could not copy to \(destination.path): \(error.localizedDescription)")
            }
        }

        guard let destination = installedURL else {
            FutterLog.write("self-install: no writable Applications folder; continuing from \(bundlePath)")
            return false
        }
        FutterLog.write("self-install: installed to \(destination.path)")

        if launch(destination) {
            FutterLog.write("self-install: relaunched installed copy")
            return true
        }
        FutterLog.write("self-install: could not relaunch installed copy; continuing from \(bundlePath)")
        return false
    }

    private static func isWritableDirectory(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            return fm.isWritableFile(atPath: url.path)
        }
        return fm.isWritableFile(atPath: url.deletingLastPathComponent().path)
    }

    private static func clearQuarantine(at url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", url.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            FutterLog.write("self-install: quarantine cleanup failed: \(error.localizedDescription)")
        }
    }

    private static func launch(_ url: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", url.path]
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            FutterLog.write("self-install: open failed: \(error.localizedDescription)")
            return false
        }
    }
}
