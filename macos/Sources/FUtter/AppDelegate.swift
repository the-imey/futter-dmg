import AppKit
import Darwin
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = AppModel.shared
    private var overlayController: OverlayController?
    private var statusItem: NSStatusItem?
    private var mainWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: .aqua)
        FutterLog.write("launch: didFinishLaunching")

        let overlay = OverlayController(model: model)
        overlayController = overlay
        model.overlayController = overlay
        overlay.setVisible(false)
        FutterLog.write("launch: overlay controller ready")

        model.onOnboardingFinished = { [weak self] in
            DispatchQueue.main.async { self?.finishOnboarding() }
        }

        model.bootstrap()
        FutterLog.write("launch: bootstrap complete")
        setupStatusItem()
        FutterLog.write("launch: status item ready")

        if CommandLine.arguments.contains("--shortcut-selftest") {
            runShortcutSelfTest()
            return
        }
        if CommandLine.arguments.contains("--overlay-selftest") {
            runOverlaySelfTest()
            return
        }

        if !model.onboardingDone {
            showOnboarding()
        } else {
            model.reconcileLoginItem()
            showMainWindow()
        }
    }

    private func startupLog(_ message: String) {
        FutterLog.write("FUtter startup: \(message)", echo: true)
    }

    private func runShortcutSelfTest() {
        let cases: [(ShortcutConfig, Bool)] = [
            (.optionDefault, true),
            (ShortcutConfig(modifiers: ShortcutConfig.controlBit, keyCode: nil, displayName: "⌃"), true),
            (ShortcutConfig(modifiers: ShortcutConfig.commandBit, keyCode: 12, displayName: "⌘Q"), false),
            (ShortcutConfig(modifiers: ShortcutConfig.commandBit, keyCode: nil, displayName: "⌘"), false),
            (ShortcutConfig(modifiers: 0, keyCode: 0, displayName: "A"), false),
            (ShortcutConfig(modifiers: 0, keyCode: 122, displayName: "F1"), true),
            (ShortcutConfig(modifiers: ShortcutConfig.optionBit, keyCode: 12, displayName: "⌥Q"), true)
        ]
        let ok = cases.allSatisfy { $0.0.isSafe == $0.1 }
        FutterLog.write("FUtter shortcut selftest: \(ok ? "ok" : "failed")", echo: true)
        exit(ok ? 0 : 1)
    }

    private func runOverlaySelfTest() {
        model.overlayMode = .listening
        model.liveWords = [DisplayWord(id: "selftest-0", text: "FUtter", join: false)]
        model.updateCapsuleSize()
        model.overlayVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let overlay = self.overlayController else {
                FutterLog.write("FUtter selftest: visible=false reason=no-controller", echo: true)
                exit(1)
            }
            let initial = overlay.overlayFrame
            let initialOK = overlay.isOverlayVisible
                && abs(initial.height - OverlayMetrics.baseHeight) < 0.6
                && initial.width >= OverlayMetrics.baseHeight
                && initial.width <= OverlayMetrics.maxWidth + 0.6

            let words = (0..<48).map { index in
                DisplayWord(id: "selftest-long-\(index)", text: "واژه\(index)", join: index > 0 && index % 5 == 0)
            }
            self.model.liveWords = words
            self.model.updateCapsuleSize()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                let expanded = overlay.overlayFrame
                let expandedOK = expanded.width <= OverlayMetrics.maxWidth + 0.6
                    && expanded.width > OverlayMetrics.baseHeight
                    && expanded.height <= OverlayMetrics.maxHeight + 0.6

                self.model.liveWords = []
                self.model.overlayMode = .processing
                self.model.updateCapsuleSize()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    let shrunk = overlay.overlayFrame
                    let shrunkOK = abs(shrunk.height - OverlayMetrics.baseHeight) < 0.6
                        && abs(shrunk.width - OverlayMetrics.baseHeight) < 0.6
                    let ok = initialOK && expandedOK && shrunkOK && overlay.isOverlayVisible
                    FutterLog.write(
                        "FUtter selftest: visible=\(overlay.isOverlayVisible) width=\(String(format: "%.1f", Double(shrunk.width))) height=\(String(format: "%.1f", Double(shrunk.height))) initial=\(initialOK) expanded=\(expandedOK) shrunk=\(shrunkOK)",
                        echo: true
                    )
                    exit(ok ? 0 : 1)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if model.onboardingDone {
                showMainWindow()
            } else {
                showOnboarding()
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshPermissions()
        model.refreshMicrophones()
        if model.onboardingDone {
            model.reconcileLoginItem()
        }
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = PixelIconPath.nsImage("audio-waveform", size: 18, color: .black)
            image.isTemplate = true
            button.image = image
            button.toolTip = "FUtter"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let open = NSMenuItem(title: "Open FUtter", action: #selector(openMainFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let setup = NSMenuItem(title: "Setup…", action: #selector(openSetupFromMenu), keyEquivalent: "")
        setup.target = self
        menu.addItem(setup)

        let diagnostics = NSMenuItem(title: "Copy Diagnostics", action: #selector(copyDiagnosticsFromMenu), keyEquivalent: "")
        diagnostics.target = self
        menu.addItem(diagnostics)

        menu.addItem(.separator())

        let language = NSMenuItem(
            title: "Language: \(languageDisplayName(model.settings.languageCode, catalog: model.catalog))",
            action: nil,
            keyEquivalent: ""
        )
        language.isEnabled = false
        menu.addItem(language)

        let stateText: String
        if model.selectedLanguageReady {
            stateText = "Model: ready offline"
        } else if model.activeDownloadPack != nil {
            stateText = "Model: downloading…"
        } else {
            stateText = "Model: not downloaded"
        }
        let state = NSMenuItem(title: stateText, action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit FUtter", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openMainFromMenu() {
        showMainWindow()
    }

    @objc private func openSetupFromMenu() {
        showOnboarding()
    }

    @objc private func copyDiagnosticsFromMenu() {
        FutterLog.copyDiagnostics()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    // MARK: Windows

    private func configureGlassWindow(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.titlebarSeparatorStyle = .none
        window.delegate = self
        if let tie = window.standardWindowButton(.zoomButton) {
            tie.isHidden = false
        }
    }

    private func showMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureGlassWindow(window)
        window.title = "FUtter"
        window.minSize = NSSize(width: 920, height: 640)
        window.setFrameAutosaveName("FUtterMainWindow")
        let hosting = NSHostingView(rootView: MainWindowView(model: model))
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        mainWindow = window
        NSApp.activate(ignoringOtherApps: true)
        startupLog("visibleWindows=\(NSApp.windows.filter(\.isVisible).count) screen=main")
    }

    private func showOnboarding() {
        if let existing = onboardingWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 720),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureGlassWindow(window)
        window.title = "Welcome to FUtter"
        window.minSize = NSSize(width: 840, height: 680)
        let hosting = NSHostingView(rootView: OnboardingView(model: model))
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        onboardingWindow = window
        NSApp.activate(ignoringOtherApps: true)
        startupLog("visibleWindows=\(NSApp.windows.filter(\.isVisible).count) screen=onboarding")
    }

    private func finishOnboarding() {
        onboardingWindow?.close()
        onboardingWindow = nil
        showMainWindow()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === mainWindow {
            mainWindow = nil
        } else if window === onboardingWindow {
            onboardingWindow = nil
        }
    }
}
