import AppKit
import SwiftUI

struct ShortcutRecorderView: View {
    @Binding var shortcut: ShortcutConfig
    var onRecordingChanged: ((Bool) -> Void)? = nil
    @State private var isRecording = false
    @State private var eventMonitor: Any?
    @State private var heldModifiers: UInt = 0
    @State private var usedKeyDuringHold = false
    @State private var validationMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    if isRecording { stop() } else { begin() }
                } label: {
                    HStack(spacing: 8) {
                        PixelIcon(name: isRecording ? "mic" : "keyboard", size: 14, color: Palette.ink)
                        Text(isRecording ? "Press shortcut…" : shortcut.displayName)
                            .monospacedDigit()
                    }
                    .frame(minWidth: 190, alignment: .leading)
                }
                .buttonStyle(SecondaryButtonStyle())
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(isRecording ? Palette.ink.opacity(0.55) : Color.clear, lineWidth: 1.5)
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

            Text(validationMessage ?? "Click, then press and release a modifier key (⌥, ⌃, ⌘, ⇧), or hold a modifier with another key. Function keys can be used alone. Escape cancels. System shortcuts such as ⌘Q, ⌘W, ⌘Space and ⌘Tab are skipped.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(validationMessage == nil ? Palette.secondary : Palette.error)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { stop() }
    }

    private func begin() {
        validationMessage = nil
        heldModifiers = 0
        usedKeyDuringHold = false
        isRecording = true
        onRecordingChanged?(true)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            self.handle(event: event)
            return nil
        }
    }

    private func stop() {
        let wasRecording = isRecording
        isRecording = false
        heldModifiers = 0
        usedKeyDuringHold = false
        if wasRecording {
            onRecordingChanged?(false)
        }
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func commit(_ config: ShortcutConfig) {
        if let message = ShortcutConfig.reservedMessage(modifiers: config.modifiers, keyCode: config.keyCode) {
            validationMessage = message
            heldModifiers = 0
            usedKeyDuringHold = false
            return
        }
        shortcut = config
        validationMessage = nil
        stop()
    }

    private func handle(event: NSEvent) {
        if event.type == .flagsChanged {
            let bits = bits(from: event.modifierFlags)
            if bits != 0 {
                // Hold the modifier(s); if no other key is pressed, releasing
                // them records a modifier-only shortcut immediately.
                heldModifiers = bits
                usedKeyDuringHold = false
                return
            }
            if heldModifiers != 0 && !usedKeyDuringHold {
                let modifiers = heldModifiers
                heldModifiers = 0
                commit(ShortcutConfig(
                    modifiers: modifiers,
                    keyCode: nil,
                    displayName: ShortcutConfig.name(for: modifiers)
                ))
                return
            }
            heldModifiers = 0
            usedKeyDuringHold = false
            return
        }

        guard event.type == .keyDown else { return }
        let bits = bits(from: event.modifierFlags)
        if event.keyCode == 53 && bits == 0 { // Escape alone cancels
            stop()
            return
        }

        let keyName = keyDisplayName(for: event)
        if bits == 0 {
            if let functionName = functionKeyName(for: event.keyCode) {
                commit(ShortcutConfig(modifiers: 0, keyCode: event.keyCode, displayName: functionName))
            } else {
                validationMessage = "Hold a modifier (⌥, ⌃, ⌘, ⇧) with a key, or press a function key alone."
            }
            return
        }

        usedKeyDuringHold = true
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

    private func functionKeyName(for keyCode: UInt16) -> String? {
        let names: [UInt16: String] = [
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18",
            80: "F19", 90: "F20"
        ]
        return names[keyCode]
    }

    private func keyDisplayName(for event: NSEvent) -> String {
        if let functionName = functionKeyName(for: event.keyCode) {
            return functionName
        }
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
