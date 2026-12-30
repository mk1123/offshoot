import Foundation

/// Bold and italic as they are typed here: `*bold*` and `_italic_`. The older `**bold**` and `__bold__` work too.
public enum Emphasis {
    /// The marks around some words, and the words.
    public struct Match { public let open: NSRange, words: NSRange, close: NSRange }

    private static let marks = CharacterSet(charactersIn: "*_")
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static let double = pattern(#"(\*\*|__)(?=[^\s*_]|[*_][^\s*_])([^\n]+?)(?<=\S)(\1)"#)
    private static let single = pattern(#"(?<![*\p{L}\p{N}\\])(\*)(?=[^\s*])([^*\n]+?)(?<=[^\s*])(\*)(?![*\p{L}\p{N}])"#)
    private static let italic = pattern(#"(?<![\w\\])(_)(?=[^\s_])([^\n]+?)(?<=[^\s_])(_)(?!\w)"#)
    /// Code, links and addresses, whose asterisks and underscores are no marks.
    private static let literal = pattern(#"`[^`\n]+`|\[\[[^\[\]\n]+\]\]|\]\([^)\n]+\)|https?://[^\s)>\]]*[^\s)>\]*_]"#)
    private static let block = pattern(#"```[\s\S]*?(?:```|\z)"#)

    /// The text with everything literal replaced by dots of the same length.
    private static func plain(_ text: String, blocks: Bool = false) -> String {
        let new = NSMutableString(string: text)
        for pattern in blocks ? [block, literal] : [literal] {
            for match in pattern.matches(in: new as String, range: NSRange(location: 0, length: new.length)) {
                new.replaceCharacters(in: match.range, with: String(repeating: "·", count: match.range.length))
            }
        }
        return new as String
    }

    private static func matches(_ pattern: NSRegularExpression, in text: String, from start: Int = 0) -> [Match] {
        pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { match in
            func part(_ index: Int) -> NSRange { NSRange(location: match.range(at: index).location + start, length: match.range(at: index).length) }
            return Match(open: part(1), words: part(2), close: part(3))
        }
    }

    public static func all(in text: String, range: NSRange) -> (bold: [Match], italic: [Match]) {
        // Asked at every key, so the text is not read letter by letter as Swift characters, which takes milliseconds in a long paragraph.
        let ns = text as NSString
        guard ns.rangeOfCharacter(from: marks, options: .literal, range: range).location != NSNotFound else { return ([], []) }
        let plain = plain(ns.substring(with: range))
        return (matches(double, in: plain, from: range.location) + matches(single, in: plain, from: range.location), matches(italic, in: plain, from: range.location))
    }

    /// The text for other apps and the website, where `*words*` would be italic.
    static func standard(_ text: String) -> String {
        let new = NSMutableString(string: text)
        for match in matches(single, in: plain(text, blocks: true)).reversed() {
            new.insert("*", at: match.close.location)
            new.insert("*", at: match.open.location)
        }
        return new as String
    }

    /// Puts marks around `words`, the selection or the word at the caret, or takes them away. `older` is another way to write the same.
    /// Only the marks are edited, so versions and faded text in the words stay.
    public static func toggled(_ mark: String, older: String? = nil, in text: String, at words: NSRange, caret: Int? = nil) -> Lists.Change {
        let ns = text as NSString, size = (mark as NSString).length, word = ns.substring(with: words)
        func edits(_ open: NSRange, _ close: NSRange, _ new: String) -> [Lists.Change.Edit] { [.init(range: close, text: new), .init(range: open, text: new)] }
        if word.allSatisfy(\.isWhitespace) {
            let caret = caret ?? words.location
            return .init(edits: [.init(range: NSRange(location: caret, length: 0), text: mark + mark)], selection: NSRange(location: caret + size, length: 0))
        }
        // An underscore counts as part of a word, so the marks may be selected too.
        if words.length > 2 * size, word.hasPrefix(mark), word.hasSuffix(mark) {
            return .init(edits: edits(NSRange(location: words.location, length: size), NSRange(location: NSMaxRange(words) - size, length: size), ""),
                         selection: NSRange(location: words.location, length: words.length - 2 * size))
        }
        for mark in [older, mark].compactMap({ $0 }) {
            let size = (mark as NSString).length, open = NSRange(location: words.location - size, length: size), close = NSRange(location: NSMaxRange(words), length: size)
            guard open.location >= 0, NSMaxRange(close) <= ns.length, ns.substring(with: open) == mark, ns.substring(with: close) == mark else { continue }
            return .init(edits: edits(open, close, ""), selection: NSRange(location: open.location, length: words.length))
        }
        return .init(edits: edits(NSRange(location: words.location, length: 0), NSRange(location: NSMaxRange(words), length: 0), mark),
                     selection: NSRange(location: words.location + size, length: words.length))
    }

    public static func removed(from line: String) -> String {
        let new = NSMutableString(string: line), plain = plain(line)
        let marks = (matches(double, in: plain) + matches(single, in: plain) + matches(italic, in: plain)).flatMap { [$0.open, $0.close] }
        for range in marks.sorted(by: { $0.location > $1.location }) where NSMaxRange(range) <= new.length { new.deleteCharacters(in: range) }
        return new as String
    }
}
