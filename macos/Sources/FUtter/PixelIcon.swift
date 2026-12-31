import AppKit
import CoreGraphics
import SwiftUI

/// Pixelarticons (https://icons.d2studio.dev/icons?set=pixelarticons) rendered
/// straight from their 24x24 path data, so macOS and Windows use the same icons.
enum PixelIconPath {
    private static let paths: [String: String] = [
        "audio-waveform": "M3 7h2v5H3zm4 0h2v13H7zm4-3h2v16h-2zm4 0h2v13h-2zM5 5h2v2H5zm4 15h2v2H9zm4-18h2v2h-2zm4 15h2v2h-2zm2-5h2v5h-2zm2-2h2v2h-2zM1 12h2v2H1z",
        "check": "M10 18H8v-2h2zm-2-2H6v-2h2zm4-2v2h-2v-2zm-6 0H4v-2h2zm8 0h-2v-2h2zm2-2h-2v-2h2zm2-2h-2V8h2zm2-2h-2V6h2z",
        "chevron-down": "M13 16h-2v-2h2zm-2-2H9v-2h2zm4 0h-2v-2h2zm-6-2H7v-2h2zm8 0h-2v-2h2zM7 10H5V8h2zm12 0h-2V8h2z",
        "circle-info": "M18 22H6v-2h12zM6 20H4v-2h2zm14 0h-2v-2h2zM4 18H2V6h2zm18 0h-2V6h2zm-9-1h-2v-6h2zm0-8h-2V7h2zM6 6H4V4h2zm14 0h-2V4h2zm-2-2H6V2h12z",
        "clock": "M6 2h12v2H6zM2 6h2v12H2zm18 0h2v12h-2zm-2-2h2v2h-2zM4 4h2v2H4zm2 18h12v-2H6zm12-2h2v-2h-2zM4 20h2v-2H4zm7-14h2v7h-2zm2 7h2v2h-2zm2 2h2v2h-2z",
        "close": "M7 19H5v-2h2zm12 0h-2v-2h2zM9 15v2H7v-2zm8 2h-2v-2h2zm-6-2H9v-2h2zm4 0h-2v-2h2zm-2-2h-2v-2h2zm-2-2H9V9h2zm4 0h-2V9h2zM9 9H7V7h2zm8 0h-2V7h2zM7 7H5V5h2zm12 0h-2V5h2z",
        "copy": "M8 6h12v2H8zM4 2h12v2H4zm2 6h2v12H6zM2 4h2v12H2zm6 16h12v2H8zM20 8h2v12h-2zm-4-4h2v2h-2zM4 16h2v2H4z",
        "download": "M21 15v4h-2v-4zm-2 4v2H5v-2zM5 15v4H3v-4zm8-12v14h-2V3zM7 11v2h10v-2zm2 2v2h2v-2zm4 0v2h2v-2zM15 11v2h2v-2z",
        "external-link": "M11 5H5v2h6zM5 7H3v12h2zm12 12H5v2h12zm2-6h-2v6h2zm-8 0H9v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v8h2zM21 3h-8v2h8z",
        "flag": "M4 2h2v20H4zM4 4h16v2H4zm12 2h2v2h-2zm-2 2h2v2h-2zm2 2h2v2h-2zM4 12h16v2H4z",
        "folder": "M4 4h6v2H4zm0 14h16v2H4zM20 8h2v10h-2zM2 6h2v12H2zm8 0h10v2H10z",
        "globe": "M6 2h12v2H6zm0 18h12v2H6zM4 4h2v2H4zm5 0h2v2H9zm0 14h2v2H9zm4 0h2v2h-2zM7 6h2v12H7zm8 0h2v12h-2zm-2-2h2v2h-2zm7 0h-2v2h2zM2 6h2v12H2zm20 0h-2v12h2zM4 18h2v2H4zm16 0h-2v2h2zM3 11h18v2H3z",
        "keyboard": "M21 21H3v-2h18zM3 19H1V5h2zm20 0h-2V5h2zm-5-2H6v-2h12zm-9-4H7v-2h2zm4 0h-2v-2h2zm4 0h-2v-2h2zM7 9H5V7h2zm4 0H9V7h2zm4 0h-2V7h2zm4 0h-2V7h2zm2-4H3V3h18z",
        "languages": "M7 2h4v2H7zM2 5h14v2H2zm9 2h2v2h-2zM9 9h2v2H9zm-2 2h2v2H7zM5 9h2v2H5zm4 4h2v2H9zm-4 0h2v2H5zm8 2h2v7h-2zm2-2h5v2h-5zm5 2h2v7h-2zm-5 2h5v2h-5z",
        "list-box": "M4 2h16v2H4zm2 5h2v2H6zm4 0h8v2h-8zm-4 4h2v2H6zm4 0h8v2h-8zm-4 4h2v2H6zm4 0h8v2h-8zm-6 5h16v2H4zM2 4h2v16H2zm18 0h2v16h-2z",
        "lock": "M5 8h14v2H5zm0 12h14v2H5zM3 10h2v10H3zm16 0h2v10h-2zM7 4h2v4H7zm2-2h6v2H9zm6 2h2v4h-2z",
        "mic": "M10 2h4v2h-4zM8 4h2v10H8zm2 10h4v2h-4zm4-10h2v10h-2zM4 10h2v6H4zm2 6h2v2H6zm2 2h8v2H8zm8-2h2v2h-2zm2-6h2v6h-2zm-7 10h2v2h-2z",
        "refresh": "M13 20H9v-2h4zm6-4h2v2h-2v2h-2v-2h-2v-2h2V8h2zM9 18H7v-2h2zM7 6h2v2H7v8H5V8H3V6h2V4h2zm8 10h-2v-2h2zm8 0h-2v-2h2zM3 10H1V8h2zm8 0H9V8h2zm6-2h-2V6h2zm-2-2h-4V4h4z",
        "shield": "M4 2h16v2H4zM2 4h2v10H2zm18 0h2v10h-2zM4 14h2v2H4zm2 2h2v2H6zm4 4h4v2h-4zm10-6h-2v2h2zm-2 2h-2v2h2zm-2 2h-2v2h2zm-6 0H8v2h2z",
        "sliders-horizontal": "M17 18h5v2h-5v2h-2v-6h2zm-4 2H2v-2h11zm-4-5H7v-2H2v-2h5V9h2zm13-2H11v-2h11zm-7-9h7v2h-7v2h-2V2h2zm-4 2H2V4h9z",
        "spinner": "M13 22h-2v-7h2zm-8-1H3v-2h2zm16-2v2h-2v-2zM7 19H5v-2h2zm12 0h-2v-2h2zM9 17H7v-2h2zm8 0h-2v-2h2zm-8-4H2v-2h7zm13 0h-7v-2h7zM9 9H7V7h2zm4 0h-2V2h2zm4 0h-2V7h2zM7 7H5V5h2zm12 0h-2V5h2zM5 5H3V3h2zm16 0h-2V3h2z",
        "text-cursor": "M5 2h4v2H5zm0 20h4v-2H5zM9 4h2v2H9zm0 16h2v-2H9zm4-16h2v2h-2zm0 16h2v-2h-2zm2-18h4v2h-4zm0 20h4v-2h-4zM11 6h2v12h-2z",
        "trash": "M18 22H6v-2h12zM9 6h6V4h2v2h5v2h-2v12h-2V8H6v12H4V8H2V6h5V4h2zm6-2H9V2h6z"
    ]

    static func cgPath(_ name: String, in rect: CGRect) -> CGPath? {
        guard let data = paths[name], rect.width > 0, rect.height > 0 else { return nil }
        let scale = min(rect.width, rect.height) / 24.0
        let offsetX = rect.midX - 12 * scale
        let offsetY = rect.midY - 12 * scale
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
        }

        let tokens = tokenize(data)
        let path = CGMutablePath()
        var index = 0
        var command: Character = "M"
        var cx: CGFloat = 0
        var cy: CGFloat = 0
        var startX: CGFloat = 0
        var startY: CGFloat = 0
        var open = false

        while index < tokens.count {
            if let first = tokens[index].first, first.isLetter {
                command = first
                index += 1
                if command == "z" || command == "Z" {
                    path.closeSubpath()
                    open = false
                    cx = startX
                    cy = startY
                    continue
                }
            }
            let relative = command.isLowercase
            switch command.uppercased() {
            case "M":
                guard index + 1 < tokens.count,
                      let x = Double(tokens[index]), let y = Double(tokens[index + 1]) else { return path }
                index += 2
                cx = CGFloat(x) + (relative ? cx : 0)
                cy = CGFloat(y) + (relative ? cy : 0)
                let p = point(cx, cy)
                path.move(to: p)
                startX = cx
                startY = cy
                open = true
                command = relative ? "l" : "L"
            case "L":
                guard index + 1 < tokens.count,
                      let x = Double(tokens[index]), let y = Double(tokens[index + 1]) else { return path }
                index += 2
                let nx = CGFloat(x) + (relative ? cx : 0)
                let ny = CGFloat(y) + (relative ? cy : 0)
                cx = nx
                cy = ny
                if open { path.addLine(to: point(cx, cy)) } else { path.move(to: point(cx, cy)); startX = cx; startY = cy; open = true }
            case "H":
                guard index < tokens.count, let x = Double(tokens[index]) else { return path }
                index += 1
                cx = CGFloat(x) + (relative ? cx : 0)
                if open { path.addLine(to: point(cx, cy)) } else { path.move(to: point(cx, cy)); open = true }
            case "V":
                guard index < tokens.count, let y = Double(tokens[index]) else { return path }
                index += 1
                cy = CGFloat(y) + (relative ? cy : 0)
                if open { path.addLine(to: point(cx, cy)) } else { path.move(to: point(cx, cy)); open = true }
            default:
                index += 1
            }
        }
        if open { path.closeSubpath() }
        return path
    }

    private static func tokenize(_ data: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in data {
            if character.isLetter {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                tokens.append(String(character))
            } else if character == " " || character == "," {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else if (character == "-" || character == "+") && !current.isEmpty {
                tokens.append(current)
                current = ""
                current.append(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    static func nsImage(_ name: String, size: CGFloat, color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext,
                  let path = cgPath(name, in: rect) else { return false }
            context.setFillColor(color.cgColor)
            context.addPath(path)
            context.fillPath()
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct PixelIcon: View {
    let name: String
    var size: CGFloat = 15
    var color: Color = Palette.ink

    var body: some View {
        PixelIconShape(name: name)
            .fill(color)
            .frame(width: size, height: size)
    }
}

struct PixelIconShape: Shape {
    let name: String

    func path(in rect: CGRect) -> Path {
        guard let cgPath = PixelIconPath.cgPath(name, in: rect) else { return Path() }
        return Path(cgPath)
    }
}
