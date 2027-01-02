import Foundation

/// Makes words into a `[name](address)` link.
public enum WebLink {
    private static let link = try! NSRegularExpression(pattern: #"\[([^\]\n]*)\]\(([^)\n]*)\)"#)

    /// The change that links the words at a selection to an address. Without an address the caret goes where it belongs. In a link that is there already, its address is selected.
    /// Nil when the words cannot be the name of a link: they are on several lines, or have square brackets.
    public static func adding(_ address: URL?, to words: NSRange, in text: String) -> Lists.Change? {
        let ns = text as NSString
        guard NSMaxRange(words) <= ns.length else { return nil }
        if let known = link.matches(in: text, range: ns.lineRange(for: words)).first(where: { $0.range.location <= words.location && NSMaxRange($0.range) >= NSMaxRange(words) && (words.length > 0 || $0.range.location < words.location && NSMaxRange($0.range) > words.location) }) {
            return .init(selection: known.range(at: 2))
        }
        var name = words
        func isSpace(_ place: Int) -> Bool { [9, 10, 13, 32].contains(ns.character(at: place)) }
        while name.length > 0, isSpace(name.location) { name.location += 1; name.length -= 1 }
        while name.length > 0, isSpace(NSMaxRange(name) - 1) { name.length -= 1 }
        if name.length == 0 { name.location = words.location }
        let chosen = ns.substring(with: name)
        guard !chosen.contains(where: { $0.isNewline || $0 == "[" || $0 == "]" }) else { return nil }
        // An address that is selected gets a name.
        if name.length > 0, WebPage.address(inLink: chosen) != nil {
            return .init(edits: [.init(range: NSRange(location: NSMaxRange(name), length: 0), text: ")"), .init(range: NSRange(location: name.location, length: 0), text: "[](")], selection: NSRange(location: name.location + 1, length: 0))
        }
        let target = address.map { $0.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29") } ?? ""
        let close = "](" + target + ")", end = name.location + 1 + name.length
        let caret = name.length == 0 ? name.location + 1 : target.isEmpty ? end + 2 : end + (close as NSString).length
        return .init(edits: [.init(range: NSRange(location: NSMaxRange(name), length: 0), text: close), .init(range: NSRange(location: name.location, length: 0), text: "[")], selection: NSRange(location: caret, length: 0))
    }
}
