import AppKit
import SwiftUI

struct ShortcutRecorderView: View {
    @Binding var shortcut: ShortcutConfig
    @State private var isRecording = false
    @State private var eventMonitor: Any?
    @State private var pendingModifiers: UInt?
    @State private var pendingTimer: Timer?
    @State private var validationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    if isRecording { stop() } else { begin() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isRecording ? "record.circle.fill" : "keyboard")
                        Text(isRecording ? "Press shortcut…" : shortcut.displayName)
                            .monospacedDigit()
                    }
                    .frame(minWidth: 190, alignment: .leading)
                }
                .buttonStyle(SecondaryButtonStyle())
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(isRecording ? Color.black.opacity(0.55) : Color.clear, lineWidth: 1.5)
                )

                Button("Reset") {
                    commit(.optionDefault)
                }
                .buttonStyle(PlainIconButtonStyle())
                .disabled(isRecording)

                if isRecording {
                    Button("Cancel") { stop() }
                        .buttonStyle(PlainIconButtonStyle())
                }
            }

            Text(validationMessage ?? "Click, then press a modifier key alone or a modifier + key combination. Escape cancels.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(validationMessage == nil ? Theme.secondaryInk : Color.red.opacity(0.78))
        }
        .onDisappear { stop() }
    }

    private func begin() {
        validationMessage = nil
        pendingModifiers = nil
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            self.handle(event: event)
            return nil
        }
    }

    private func stop() {
        isRecording = false
        pendingTimer?.invalidate()
        pendingTimer = nil
        pendingModifiers = nil
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func commit(_ config: ShortcutConfig) {
        shortcut = config
        validationMessage = nil
        stop()
    }

    private func handle(event: NSEvent) {
        if event.type == .flagsChanged {
            let bits = bits(from: event.modifierFlags)
            guard bits != 0 else {
                pendingTimer?.invalidate()
                pendingTimer = nil
                pendingModifiers = nil
                return
            }
            pendingModifiers = bits
            pendingTimer?.invalidate()
            pendingTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { _ in
                DispatchQueue.main.async {
                    guard self.isRecording, let bits = self.pendingModifiers else { return }
                    self.commit(ShortcutConfig(modifiers: bits, keyCode: nil, displayName: ShortcutConfig.name(for: bits)))
                }
            }
            return
        }

        guard event.type == .keyDown else { return }
        if event.keyCode == 53 { // Escape
            stop()
            return
        }
        let bits = bits(from: event.modifierFlags)
        guard bits != 0 else {
            validationMessage = "Add a modifier key so typing is not captured."
            return
        }
        let keyName = keyDisplayName(for: event)
        pendingTimer?.invalidate()
        pendingTimer = nil
        pendingModifiers = nil
        let display = ShortcutConfig.name(for: bits) + " + " + keyName
        commit(ShortcutConfig(modifiers: bits, keyCode: event.keyCode, displayName: display))
    }

    private func bits(from flags: NSEvent.ModifierFlags) -> UInt {
        var bits: UInt = 0
        if flags.contains(.option) { bits |= ShortcutConfig.optionBit }
        if flags.contains(.control) { bits |= ShortcutConfig.controlBit }
        if flags.contains(.shift) { bits |= ShortcutConfig.shiftBit }
        if flags.contains(.command) { bits |= ShortcutConfig.commandBit }
        return bits
    }

    private func keyDisplayName(for event: NSEvent) -> String {
        switch event.keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            if let chars = event.charactersIgnoringModifiers, let first = chars.first {
                return String(first).uppercased()
            }
            return "Key \(event.keyCode)"
        }
    }
}
