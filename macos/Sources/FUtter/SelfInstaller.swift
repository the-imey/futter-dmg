import AppKit
import Darwin
import Foundation

/// When FUtter is opened from Downloads, a mounted DMG or a translocated path,
/// copy the app into /Applications (or ~/Applications) and relaunch it there.
/// The install is staged first so a failed copy never deletes a working copy.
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
        terminateOtherCopies()

        let candidates = [applications, userApplications]
        var installedURL: URL?
        for directory in candidates {
            let destination = directory.appendingPathComponent("FUtter.app", isDirectory: true)
            if installAtomic(from: bundleURL, to: destination, directory: directory) {
                installedURL = destination
                break
            }
        }

        guard let destination = installedURL else {
            FutterLog.write("self-install: no writable Applications folder; continuing from \(bundlePath)")
            return false
        }
        FutterLog.write("self-install: installed to \(destination.path)")
        clearQuarantine(at: destination)

        if launch(destination) {
            FutterLog.write("self-install: relaunched installed copy")
            return true
        }
        FutterLog.write("self-install: could not relaunch installed copy; continuing from \(bundlePath)")
        return false
    }

    /// Copies to a hidden staging name in the same folder, checks the signature,
    /// then swaps it into place with a backup that is restored on failure.
    static func installAtomic(from source: URL, to destination: URL, directory: URL) -> Bool {
        let fm = FileManager.default
        let nonce = UUID().uuidString
        let staging = directory.appendingPathComponent(".FUtter.installing-\(nonce).app", isDirectory: true)
        let backup = directory.appendingPathComponent(".FUtter.backup-\(nonce).app", isDirectory: true)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            FutterLog.write("self-install: cannot create \(directory.path): \(error.localizedDescription)")
            return false
        }

        guard runTool("/usr/bin/ditto", [source.path, staging.path]) else {
            FutterLog.write("self-install: ditto failed copying to \(staging.path)")
            try? fm.removeItem(at: staging)
            return false
        }
        guard verifySignature(staging) else {
            FutterLog.write("self-install: copied app failed codesign verification")
            try? fm.removeItem(at: staging)
            return false
        }

        var movedOld = false
        if fm.fileExists(atPath: destination.path) {
            do {
                try fm.moveItem(at: destination, to: backup)
                movedOld = true
            } catch {
                FutterLog.write("self-install: cannot move old app aside: \(error.localizedDescription)")
                try? fm.removeItem(at: staging)
                return false
            }
        }
        do {
            try fm.moveItem(at: staging, to: destination)
        } catch {
            FutterLog.write("self-install: cannot install staged app: \(error.localizedDescription)")
            try? fm.removeItem(at: staging)
            if movedOld {
                try? fm.moveItem(at: backup, to: destination)
            }
            return false
        }
        if movedOld {
            try? fm.removeItem(at: backup)
        }
        return true
    }

    private static func terminateOtherCopies() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.the-imey.futter"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != getpid() }
        guard !others.isEmpty else { return }
        for app in others {
            app.terminate()
        }
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline && others.contains(where: { !$0.isTerminated }) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private static func verifySignature(_ bundle: URL) -> Bool {
        runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle.path])
    }

    private static func runTool(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            FutterLog.write("self-install: \(path) failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func clearQuarantine(at url: URL) {
        _ = runTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", url.path])
    }

    private static func launch(_ url: URL) -> Bool {
        runTool("/usr/bin/open", ["-n", url.path])
    }

    /// CI check for the staging/copy/signature/swap path. It never touches
    /// /Applications and never launches the copied app.
    static func runSelfTest() -> Int32 {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("futter-install-\(UUID().uuidString)", isDirectory: true)
        let destination = root.appendingPathComponent("FUtter.app", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let source = Bundle.main.bundleURL
        let ok = installAtomic(from: source, to: destination, directory: root)
            && fm.isExecutableFile(atPath: destination.appendingPathComponent("Contents/MacOS/FUtter").path)
            && verifySignature(destination)
        FutterLog.write("FUtter self-install selftest: \(ok ? "ok" : "failed")", echo: true)
        return ok ? 0 : 1
    }
}
