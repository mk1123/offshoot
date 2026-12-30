import AppKit
import OffshootCore

/// The searches saved in The Archive, with the shortcuts set there.
struct SavedSearch {
    struct Shortcut { let keyCode: Int; let modifiers: Int }
    let title: String
    let searchString: String
    let shortcut: Shortcut?

    static func all() -> [SavedSearch] {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TheArchive/saved_searches.plist")
        guard let data = try? Data(contentsOf: file),
              let items = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let title = item["title"] as? String, let search = item["searchString"] as? String else { return nil }
            let shortcut = (item["shortcut"] as? [String: Any]).flatMap { keys -> Shortcut? in
                guard let code = keys["keyCode"] as? Int, let modifiers = keys["modifiers"] as? Int else { return nil }
                return Shortcut(keyCode: code, modifiers: modifiers)
            }
            // The old website published notes with this line. The new one has its own copies.
            return SavedSearch(title: title, searchString: search == "publish: true" ? Search.published : search, shortcut: shortcut)
        }
    }

    private static let keys: [Int: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 25: "9", 26: "7", 28: "8", 29: "0", 31: "o", 32: "u", 34: "i", 35: "p", 37: "l", 38: "j",
        40: "k", 45: "n", 46: "m", 53: "\u{1B}",
    ]

    var key: String { shortcut.flatMap { Self.keys[$0.keyCode] } ?? "" }

    /// The Archive stores the modifier bits of the older Carbon keyboard API.
    var modifiers: NSEvent.ModifierFlags {
        let bits = shortcut?.modifiers ?? 0
        var flags: NSEvent.ModifierFlags = []
        if bits & 256 != 0 { flags.insert(.command) }
        if bits & 512 != 0 { flags.insert(.shift) }
        if bits & 2048 != 0 { flags.insert(.option) }
        if bits & 4096 != 0 { flags.insert(.control) }
        return flags
    }
}
