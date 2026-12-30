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

    private func runOverlaySelfTest() {
        model.overlayMode = .listening
        model.liveWords = [DisplayWord(id: "selftest-0", text: "FUtter", join: false)]
        model.updateCapsuleSize()
        model.overlayVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let overlay = self.overlayController else {
                FutterLog.write("FUtter selftest: visible=false reason=no-controller", echo: true)
                exit(1)
            }
            let frame = overlay.overlayFrame
            let visible = overlay.isOverlayVisible
            let heightOK = abs(frame.height - OverlayMetrics.baseHeight) < 0.6
            let widthOK = frame.width >= OverlayMetrics.baseHeight && frame.width <= OverlayMetrics.maxWidth + 0.6
            FutterLog.write(
                "FUtter selftest: visible=\(visible) width=\(String(format: "%.1f", Double(frame.width))) height=\(String(format: "%.1f", Double(frame.height)))",
                echo: true
            )
            exit(visible && heightOK && widthOK ? 0 : 1)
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
        if model.onboardingDone {
            model.reconcileLoginItem()
        }
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "FUtter")
            image?.isTemplate = true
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
