#if canImport(UIKit)
import Foundation
import OffshootStyle

public enum PhoneFonts { public static func load(from folder: URL) { Theme.loadFonts(from: folder, named: "geistmono") } }
#endif
