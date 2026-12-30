import AppKit
import SwiftUI

final class OverlayController {
    static let panelSize = NSSize(width: 960, height: 540)

    private let model: AppModel
    private let panel: NSPanel

    init(model: AppModel) {
        self.model = model
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: OverlayController.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.animationBehavior = .none

        let hosting = NSHostingView(rootView: OverlayView(model: model))
        hosting.frame = NSRect(origin: .zero, size: OverlayController.panelSize)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.orderOut(nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func screensChanged() {
        positionPanel()
    }

    func setVisible(_ visible: Bool) {
        if visible {
            positionPanel()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let height = min(OverlayController.panelSize.height, max(220, frame.height - 24))
        let origin = NSPoint(
            x: frame.midX - OverlayController.panelSize.width / 2,
            y: frame.minY + 10
        )
        panel.setFrame(
            NSRect(origin: origin, size: NSSize(width: OverlayController.panelSize.width, height: height)),
            display: true
        )
    }
}
