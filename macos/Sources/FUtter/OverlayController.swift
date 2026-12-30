import AppKit
import QuartzCore

final class OverlayController {
    private weak var model: AppModel?
    private let panel: NSPanel
    private let overlayView: OverlayView
    private var currentSize = NSSize(width: OverlayMetrics.baseHeight, height: OverlayMetrics.baseHeight)
    private var isVisible = false
    private var sizeGeneration = 0

    init(model: AppModel) {
        self.model = model
        let initialRect = NSRect(origin: .zero, size: NSSize(
            width: OverlayMetrics.baseHeight,
            height: OverlayMetrics.baseHeight
        ))
        panel = NSPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayView = OverlayView(frame: NSRect(origin: .zero, size: initialRect.size))
        overlayView.autoresizingMask = [.width, .height]

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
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
        panel.appearance = NSAppearance(named: .aqua)
        panel.contentView = overlayView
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

    var isOverlayVisible: Bool {
        panel.isVisible
    }

    var overlayFrame: NSRect {
        panel.frame
    }

    @objc private func screensChanged() {
        guard isVisible else { return }
        stateDidChange(animated: false)
    }

    func setVisible(_ visible: Bool) {
        if visible {
            guard isVisible == false else { return }
            isVisible = true
            overlayView.setOverlayVisible(true)
            stateDidChange(animated: false)
            panel.orderFrontRegardless()
            FutterLog.write(
                "overlay shown width=\(String(format: "%.1f", Double(panel.frame.width))) height=\(String(format: "%.1f", Double(panel.frame.height)))"
            )
        } else {
            guard isVisible else {
                panel.orderOut(nil)
                return
            }
            isVisible = false
            overlayView.setOverlayVisible(false)
            panel.orderOut(nil)
            FutterLog.write("overlay hidden")
        }
    }

    func updateLevel(_ level: Double) {
        overlayView.level = level
    }

    func stateDidChange(animated: Bool = true) {
        guard let model else { return }
        guard let screen = targetScreen() else { return }
        let visibleFrame = screen.visibleFrame
        let maxAllowedWidth = min(OverlayMetrics.maxWidth, visibleFrame.width * 0.8)
        let width = max(OverlayMetrics.baseHeight, min(model.capsuleWidth, maxAllowedWidth))
        let maxAllowedHeight = max(
            OverlayMetrics.baseHeight,
            min(OverlayMetrics.maxHeight, visibleFrame.height - OverlayMetrics.bottomGap - 8)
        )
        let height = max(OverlayMetrics.baseHeight, min(model.capsuleHeight, maxAllowedHeight))
        let targetSize = NSSize(width: width, height: height)
        let snapshot = OverlaySnapshot(
            mode: model.overlayMode,
            notice: model.overlayNotice,
            words: model.liveWords,
            languageCode: model.settings.languageCode,
            isRTL: model.overlayIsRTL
        )
        overlayView.apply(snapshot: snapshot)
        applySize(targetSize, on: screen, animated: animated)
    }

    private func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func targetFrame(for size: NSSize, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let width = min(size.width, visible.width)
        let height = min(size.height, max(OverlayMetrics.baseHeight, visible.height - OverlayMetrics.bottomGap))
        let origin = NSPoint(
            x: visible.midX - width / 2,
            y: visible.minY + OverlayMetrics.bottomGap
        )
        return NSRect(origin: origin, size: NSSize(width: width, height: height))
    }

    private func applySize(_ size: NSSize, on screen: NSScreen, animated: Bool) {
        let frame = targetFrame(for: size, on: screen)
        let changed = abs(currentSize.width - size.width) > 0.25 || abs(currentSize.height - size.height) > 0.25
        currentSize = size
        sizeGeneration += 1
        let generation = sizeGeneration
        if animated && panel.isVisible && changed {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                guard let self, self.panel.isVisible, self.sizeGeneration == generation else { return }
                self.panel.setFrame(frame, display: true)
                self.panel.invalidateShadow()
                self.overlayView.needsLayout = true
                self.overlayView.layoutSubtreeIfNeeded()
            }
            return
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        overlayView.needsLayout = true
        overlayView.layoutSubtreeIfNeeded()
    }
}
