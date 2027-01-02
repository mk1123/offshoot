#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Every colour, size and duration in the app.
public enum Theme {
    package static let background = color(light: 0xFDFDFC, dark: 0x161617)
    package static let raised = color(light: 0xFFFFFF, dark: 0x232325)
    package static let text = color(light: 0x1C1C1E, dark: 0xE6E6E4)
    package static let secondary = color(light: 0x8A8A8E, dark: 0x85858A)
    package static let faint = color(light: 0xBFBFC3, dark: 0x505055)
    /// The dash or number of a list item.
    package static let marker = color(light: 0xF04E98, dark: 0xF07AAF)
    package static let hairline = color(light: 0xE7E7E5, dark: 0x2A2A2C)
    package static let accent = color(light: 0x2F6BDE, dark: 0x7FB0FF)
    /// The bar at the top of the pane in use.
    package static let focusBar = color(light: 0x8FBCF7, dark: 0x5C8FD6)
    package static let selectedRow = color(light: 0xEFF3FB, dark: 0x323741)

    /// Text the writer is trying the note without.
    package static let ghost = color(light: 0xD9D9DB, dark: 0x3A3A3E)
    /// The same, suggested by an AI.
    package static let ghostAI = color(light: 0xBDCDEC, dark: 0x3F5170)
    /// Text an AI added.
    package static let aiText = color(light: 0x5F7FB8, dark: 0x9DB4DA)
    package static let underline = color(light: 0xC3CCDD, dark: 0x49536A)
    package static let dot = color(light: 0xB4BDCF, dark: 0x5E6880)
    /// Behind the passage whose versions are listed.
    package static let passage = color(light: 0xE9F0FD, dark: 0x262E3D)

    package static let highlight = color(light: 0xFFE9A8, dark: 0x5A4A17)

    package static let barHeight: CGFloat = 52
    package static let listWidth: CGFloat = 300
    package static let listWidths: ClosedRange<CGFloat> = 160...600
    package static let rowHeight: CGFloat = 48
    package static let paneMinWidth: CGFloat = 380
    package static let paneMinHeight: CGFloat = 170
    /// The smallest a pane can be dragged to.
    package static let paneLeast = CGSize(width: 200, height: 100)
    package static let overflowWidth: CGFloat = 320
    package static let overflowWidths: ClosedRange<CGFloat> = 200...600
    package static let headerHeight: CGFloat = 52
    package static let minMargin: CGFloat = 32
    /// The least margin of a note, which holds the numbers beside thoughts and keeps them away from the edge.
    package static let minNoteMargin: CGFloat = 56
    /// The most room between the text and the number beside it, so that in a wide margin it stays near its line.
    package static let numberGap: CGFloat = 18
    /// Longest line, in characters.
    package static let columns: CGFloat = 84
    package static let unfocusedAlpha: CGFloat = 0.72

    package static let defaultTextSize: CGFloat = 14
    package static let textSizes: ClosedRange<CGFloat> = 11...24

    /// The height of every line in a note, for a text size of 1. Headings and list items get no more, so that the distance between lines never changes.
    package static let lineHeight: CGFloat = 1.65

    package enum Weight: String, CaseIterable { case regular = "", medium = "medium", semibold = "bold" }

    private struct Face: Hashable { let name: String, size: CGFloat }
    private static var faces: [String: CTFontDescriptor] = [:]
    private static var fonts: [Face: PlatformFont] = [:]

    package static func font(_ size: CGFloat, _ weight: Weight = .regular, italic: Bool = false) -> PlatformFont {
        let name = (weight == .semibold ? "bold" : "") + (italic ? "italic" : ""), face = Face(name: name.isEmpty ? "regular" : name, size: size)
        if let font = fonts[face] { return font }
        guard let descriptor = faces[face.name] else { return .monospacedSystemFont(ofSize: size, weight: .regular) }
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil) as PlatformFont
        fonts[face] = font
        return font
    }

    /// Reads the font from the files the app ships with: Pragmasevka on the Mac, and Geist Mono, whose letters are less tall, on the iPhone. Fonts are never looked up by name, because another version may be installed.
    public static func loadFonts(from folder: URL, named family: String = "pragmasevka") {
        // Joined signs such as `->` would hide what was typed, and the caret could not go between them.
        let plain = [kCTFontFeatureSettingsAttribute: ["calt", "dlig", "liga"].map { [kCTFontOpenTypeFeatureTag: $0, kCTFontOpenTypeFeatureValue: 0] as [CFString: Any] }] as CFDictionary
        for name in ["regular", "italic", "bold", "bolditalic"] {
            let file = folder.appendingPathComponent("\(family)-\(name).ttf")
            guard let found = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first else { continue }
            faces[name] = CTFontDescriptorCreateCopyWithAttributes(found, plain)
        }
        fonts = [:]
    }

    private static func color(light: Int, dark: Int) -> PlatformColor {
        func color(_ hex: Int) -> PlatformColor {
            PlatformColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        #if canImport(AppKit)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) }
        #else
        return UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) }
        #endif
    }
}
