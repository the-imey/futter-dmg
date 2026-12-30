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
}

// MARK: - Settings and history

struct AppSettings: Codable, Equatable {
    var languageCode: String = "fa"
    var shortcut: ShortcutConfig = .optionDefault
    var startAtLogin: Bool = true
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

    static func persianNSFont(size: CGFloat) -> NSFont {
        registerIfNeeded()
        if let name = postScriptName, let font = NSFont(name: name, size: size) {
            return font
        }
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        if let rounded = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: rounded, size: size) ?? base
        }
        return base
    }

    static func persianFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        registerIfNeeded()
        if let name = postScriptName {
            return .custom(name, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - Permissions

enum PermissionKind: String, CaseIterable, Identifiable {
    case microphone
    case inputMonitoring
    case accessibility
    case postEvents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: return "Microphone"
        case .inputMonitoring: return "Global shortcut"
        case .accessibility: return "Focused text field"
        case .postEvents: return "Paste into other apps"
        }
    }

    var detail: String {
        switch self {
        case .microphone:
            return "Needed to capture your voice for on-device dictation."
        case .inputMonitoring:
            return "Lets FUtter notice when you hold and release the shortcut in any app."
        case .accessibility:
            return "Used only to check whether the previously focused field can receive text."
        case .postEvents:
            return "Used to paste the finished transcript into the field you were typing in. Without it, the text is copied."
        }
    }

    var symbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .inputMonitoring: return "keyboard"
        case .accessibility: return "text.cursor"
        case .postEvents: return "doc.on.clipboard"
        }
    }

    var settingsURL: URL? {
        let suffix: String
        switch self {
        case .microphone: suffix = "Privacy_Microphone"
        case .inputMonitoring: suffix = "Privacy_ListenEvent"
        case .accessibility, .postEvents: suffix = "Privacy_Accessibility"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(suffix)")
    }
}

struct PermissionState: Equatable {
    var microphone = false
    var inputMonitoring = false
    var accessibility = false
    var postEvents = false

    func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .microphone: return microphone
        case .inputMonitoring: return inputMonitoring
        case .accessibility: return accessibility
        case .postEvents: return postEvents
        }
    }

    var allGranted: Bool {
        microphone && inputMonitoring && accessibility && postEvents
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
