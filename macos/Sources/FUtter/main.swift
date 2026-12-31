import AppKit
import Darwin
import Foundation

FutterLog.install()
if CommandLine.arguments.contains("--self-install-selftest") {
    exit(SelfInstaller.runSelfTest())
}
let application = NSApplication.shared
if SelfInstaller.runIfNeeded(arguments: CommandLine.arguments) {
    exit(0)
}
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
