import AppKit
import CoreText
import Foundation
import SwiftUI

struct FutterError: LocalizedError, Equatable {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

// MARK: - Shortcut

struct ShortcutConfig: Codable, Equatable {
    // Bits used by the local shortcut matcher, independent of AppKit raw values.
    var modifiers: UInt
    var keyCode: UInt16?
    var displayName: String

    static let optionBit: UInt = 1 << 0
    static let controlBit: UInt = 1 << 1
    static let shiftBit: UInt = 1 << 2
    static let commandBit: UInt = 1 << 3

    static let optionDefault = ShortcutConfig(
        modifiers: optionBit,
        keyCode: nil,
        displayName: "⌥ Option"
    )

    static func name(for modifiers: UInt) -> String {
        var parts: [String] = []
        if modifiers & controlBit != 0 { parts.append("⌃ Control") }
        if modifiers & optionBit != 0 { parts.append("⌥ Option") }
        if modifiers & shiftBit != 0 { parts.append("⇧ Shift") }
        if modifiers & commandBit != 0 { parts.append("⌘ Command") }
        return parts.isEmpty ? "None" : parts.joined(separator: " + ")
    }

    var isModifierOnly: Bool { keyCode == nil }

    /// Returns a message when a combination cannot be used safely as a
    /// push-to-talk key. Command combinations reach app menus and can close or
    /// quit windows, and holding a modifier alone must not be an empty shortcut.
    static func reservedMessage(modifiers: UInt, keyCode: UInt16?) -> String? {
        let command = modifiers & commandBit != 0
        let option = modifiers & optionBit != 0
        let control = modifiers & controlBit != 0
        let shift = modifiers & shiftBit != 0

        if let keyCode {
            let functionKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90].contains(keyCode)
            if modifiers == 0 && !functionKey {
                return "Hold a modifier (⌥, ⌃, ⇧) with a key, or press a function key alone."
            }
            if command {
                switch keyCode {
                case 12: return "⌘Q quits the active app. Pick another shortcut."
                case 13: return "⌘W closes the active window. Pick another shortcut."
                case 4: return "⌘H hides the active app. Pick another shortcut."
                case 46: return "⌘M minimizes the active window. Pick another shortcut."
                case 48: return "⌘Tab switches between apps. Pick another shortcut."
                case 49: return "⌘Space opens Spotlight. Pick another shortcut."
                case 50: return "⌘` cycles windows. Pick another shortcut."
                case 20, 21, 23:
                    if shift { return "⌘⇧3/4/5 takes a screenshot. Pick another shortcut." }
                case 53:
                    if option { return "⌥⌘Esc opens Force Quit. Pick another shortcut." }
                default:
                    break
                }
                return "Combinations containing ⌘ can trigger macOS or app menus. Use Option, Control or Shift instead."
            }
            if control && !option && !shift && [123, 124, 125, 126].contains(keyCode) {
                return "Control-arrow switches Spaces or Mission Control. Pick another shortcut."
            }
            if keyCode == 49 && control && shift {
                return "⌃⇧Space can switch input sources. Pick another shortcut."
            }
            return nil
        }

        if modifiers == 0 {
            return "Press a modifier key or a function key to record a shortcut."
        }
        if command {
            return "Command alone can trigger menu shortcuts while held. Use ⌥ Option, ⌃ Control or ⇧ Shift."
        }
        return nil
    }

    var validationMessage: String? {
        ShortcutConfig.reservedMessage(modifiers: modifiers, keyCode: keyCode)
    }

    var isSafe: Bool { validationMessage == nil }
}

final class ShortcutFlags {
    static func flags(for modifiers: UInt) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers & ShortcutConfig.optionBit != 0 { flags.insert(.maskAlternate) }
        if modifiers & ShortcutConfig.controlBit != 0 { flags.insert(.maskControl) }
        if modifiers & ShortcutConfig.shiftBit != 0 { flags.insert(.maskShift) }
        if modifiers & ShortcutConfig.commandBit != 0 { flags.insert(.maskCommand) }
        return flags
    }

    static let relevant: CGEventFlags = [.maskAlternate, .maskControl, .maskShift, .maskCommand]

    static func bits(from flags: CGEventFlags) -> UInt {
        var bits: UInt = 0
        if flags.contains(.maskAlternate) { bits |= ShortcutConfig.optionBit }
        if flags.contains(.maskControl) { bits |= ShortcutConfig.controlBit }
        if flags.contains(.maskShift) { bits |= ShortcutConfig.shiftBit }
        if flags.contains(.maskCommand) { bits |= ShortcutConfig.commandBit }
        return bits
    }

    static func bits(from flags: NSEvent.ModifierFlags) -> UInt {
        var bits: UInt = 0
        if flags.contains(.option) { bits |= ShortcutConfig.optionBit }
        if flags.contains(.control) { bits |= ShortcutConfig.controlBit }
        if flags.contains(.shift) { bits |= ShortcutConfig.shiftBit }
        if flags.contains(.command) { bits |= ShortcutConfig.commandBit }
        return bits
    }
}

// MARK: - Settings and history

struct AppSettings: Codable, Equatable {
    var languageCode: String = "fa"
    var shortcut: ShortcutConfig = .optionDefault
    var startAtLogin: Bool = true
    var microphoneUID: String? = nil
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let text: String
    let languageCode: String
    let createdAt: Date
    let durationSeconds: Double
}

struct CoreWord: Decodable, Equatable {
    let text: String
    let start: Double
    let end: Double
    let join: Bool

    enum CodingKeys: String, CodingKey { case text, start, end, join }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        start = try container.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try container.decodeIfPresent(Double.self, forKey: .end) ?? 0
        join = try container.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

struct StreamEvent: Decodable {
    let type: String
    let words: [CoreWord]?
    let open: [CoreWord]?
    let tail: [CoreWord]?
}

struct DisplayWord: Identifiable, Equatable {
    let id: String
    let text: String
    let join: Bool
}

func joinWords(_ words: [CoreWord]) -> String {
    var result = ""
    for (index, word) in words.enumerated() {
        if index == 0 {
            result = word.text
        } else if word.join {
            result += word.text
        } else {
            result += " " + word.text
        }
    }
    return result
}

func displayWords(committed: [CoreWord], partial: [CoreWord]) -> [DisplayWord] {
    let all = committed + partial
    return all.enumerated().map { index, word in
        DisplayWord(id: "\(index)-\(word.text)", text: word.text, join: word.join)
    }
}

// MARK: - Fonts

enum FontRegistry {
    private static let registered: Void = {
        let url = bundledFontURL()
        guard let url else {
            NSLog("FUtter: Yekan Bakh font is missing from the app bundle")
            return
        }
        var error: Unmanaged<CFError>?
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        if let error {
            NSLog("FUtter: font registration: \(error.takeRetainedValue())")
        }
        if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
           let descriptor = descriptors.first,
           let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String {
            postScriptName = name
        } else {
            postScriptName = "YekanBakhFaNum-VF"
        }
    }()

    private(set) static var postScriptName: String?

    /// Prefer the font copied directly into Contents/Resources so startup does
    /// not depend on the SwiftPM resource-bundle accessor (which calls fatalError
    /// when the bundle name or placement is unexpected).
    private static func bundledFontURL() -> URL? {
        if let direct = Bundle.main.url(forResource: "YekanBakhFaNum-VF", withExtension: "ttf") {
            return direct
        }
        return Bundle.main.url(forResource: "YekanBakhFaNum-VF", withExtension: "ttf", subdirectory: "Resources")
            ?? Bundle.module.url(forResource: "YekanBakhFaNum-VF", withExtension: "ttf", subdirectory: "Resources")
    }

    static func registerIfNeeded() {
        _ = registered
    }

    static var persianName: String? {
        registerIfNeeded()
        return postScriptName
    }

    static func persianNSFont(size: CGFloat, weight: PersianWeight = .medium) -> NSFont {
        registerIfNeeded()
        if let name = postScriptName {
            if let font = variedFont(name: name, size: size, weight: weight) {
                return font as NSFont
            }
            if let font = NSFont(name: name, size: size) {
                return font
            }
        }
        let base = NSFont.systemFont(ofSize: size, weight: weight == .medium ? .medium : .regular)
        if let rounded = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: rounded, size: size) ?? base
        }
        return base
    }

    static func persianFont(size: CGFloat, weight: PersianWeight = .medium) -> Font {
        registerIfNeeded()
        if postScriptName != nil {
            return Font(persianNSFont(size: size, weight: weight) as CTFont)
        }
        return .system(size: size, weight: weight == .medium ? .medium : .regular)
    }

    private static func fourCC(_ value: String) -> UInt32 {
        value.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    /// Yekan Bakh Variable defaults to a width/weight instance that SwiftUI's
    /// `.custom` can expose as expanded or heavier than wanted. Build the font
    /// from Core Text with normal width (100) and regular/medium weight (400/500).
    private static func variedFont(name: String, size: CGFloat, weight: PersianWeight) -> CTFont? {
        let base = CTFontCreateWithName(name as CFString, size, nil)
        guard let axes = CTFontCopyVariationAxes(base) as? [[String: Any]], !axes.isEmpty else {
            return base
        }
        var descriptor = CTFontDescriptorCreateWithNameAndSize(name as CFString, size)
        let weightCode = fourCC("wght")
        let widthCode = fourCC("wdth")
        for axis in axes {
            guard let identifier = axis[kCTFontVariationAxisIdentifierKey as String] as? NSNumber else { continue }
            let code = identifier.uint32Value
            guard code == weightCode || code == widthCode else { continue }
            let minimum = (axis[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue ?? 0
            let maximum = (axis[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue ?? 1000
            let defaultValue = (axis[kCTFontVariationAxisDefaultValueKey as String] as? NSNumber)?.doubleValue ?? 400
            let value: Double
            if code == weightCode {
                value = min(max(Double(weight.rawValue), minimum), maximum)
            } else {
                value = (100 >= minimum && 100 <= maximum) ? 100 : defaultValue
            }
            descriptor = CTFontDescriptorCreateCopyWithVariation(descriptor, identifier as CFNumber, CGFloat(value))
        }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }
}

enum PersianWeight: CGFloat {
    case regular = 400
    case medium = 500
}

// MARK: - Permissions

enum PermissionKind: String, CaseIterable, Identifiable {
    case microphone
    case inputMonitoring
    case accessibility

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .inputMonitoring: return "Input Monitoring"
        case .accessibility: return "Accessibility"
        }
    }

    var detail: String {
        switch self {
        case .microphone:
            return "Needed to capture your voice for on-device dictation."
        case .inputMonitoring:
            return "Required for FUtter to notice the hold-to-talk shortcut while another app is active. macOS may ask you to restart FUtter after you enable it."
        case .accessibility:
            return "Required to paste the finished transcript into the focused field and to fall back to a standard key-event tap for the shortcut."
        }
    }

    var symbol: String {
        switch self {
        case .microphone: return "mic"
        case .inputMonitoring: return "keyboard"
        case .accessibility: return "text-cursor"
        }
    }

    var settingsURL: URL? {
        let suffix: String
        switch self {
        case .microphone: suffix = "Privacy_Microphone"
        case .inputMonitoring: suffix = "Privacy_ListenEvent"
        case .accessibility: suffix = "Privacy_Accessibility"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(suffix)")
    }
}

struct PermissionState: Equatable {
    var microphone = false
    var inputMonitoring = false
    var accessibility = false

    func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .microphone: return microphone
        case .inputMonitoring: return inputMonitoring
        case .accessibility: return accessibility
        }
    }

    var allGranted: Bool {
        microphone && inputMonitoring && accessibility
    }
}

// MARK: - Formatting helpers

extension Date {
    var historyTimestamp: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: self)
    }
}

func languageDisplayName(_ code: String, catalog: Catalog?) -> String {
    if let language = catalog?.language(code) {
        return language.name
    }
    return code.uppercased()
}
