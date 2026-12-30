import AppKit
import Darwin
import Foundation

FutterLog.install()
if SelfInstaller.runIfNeeded(arguments: CommandLine.arguments) {
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
