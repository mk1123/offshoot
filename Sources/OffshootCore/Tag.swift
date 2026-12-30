import Foundation

/// Tags the app itself reads. They are ordinary text in the note, so they sync with it.
public enum Tag {
    public static let inbox = "#inbox"
    public static let pinned = "#pinned"

    private static func pattern(_ tag: String) -> String { #"(?<![\w#&/\[(])"# + NSRegularExpression.escapedPattern(for: tag) + #"(?![\w/-])"# }

    public static func isOn(_ text: String, _ tag: String) -> Bool { text.range(of: pattern(tag), options: [.regularExpression, .caseInsensitive]) != nil }

    /// Adds a tag to the note's last line when that already holds only tags, else below the text.
    static func added(_ tag: String, to text: String) -> String {
        var end = text.reversed().prefix { $0.isWhitespace }.count
        if text.dropLast(end).split(separator: "\n", omittingEmptySubsequences: false).last == "#", end > 0 { end -= 1 } // the space that makes an empty heading one
        let body = String(text.dropLast(end)), rest = String(text.suffix(end))
        let last = body.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let isTags = !last.isEmpty && last.split(separator: " ").allSatisfy { $0.count > 1 && $0.hasPrefix("#") && !$0.hasPrefix("##") }
        return body + (isTags ? " " : "\n\n") + tag + rest
    }

    /// A line that holds only tags, with or without `tags:` in front.
    private static let line = try! NSRegularExpression(pattern: #"^(tags:)?[ \t]*(?:#[\w/-]*[ \t]*)*$"#, options: [.anchorsMatchLines, .caseInsensitive])

    static func lines(_ text: String) -> [NSTextCheckingResult] {
        line.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).filter { $0.range.length > 0 }
    }

    /// Adds a tag where the note keeps its tags: on its last `tags:` line, else at its end.
    static func placed(_ tag: String, in text: String) -> String {
        guard let line = lines(text).last(where: { $0.range(at: 1).length > 0 }) else { return added(tag, to: text) }
        let ns = text as NSString
        return ns.replacingCharacters(in: line.range, with: ns.substring(with: line.range).trimmingCharacters(in: .whitespaces) + " " + tag)
    }

    static func removed(_ tag: String, from text: String) -> String {
        let found = pattern(tag)
        // Alone on its line, it takes the blank line above it along.
        return text.replacingOccurrences(of: #"\n?\n[ \t]*"# + found + #"[ \t]*(?=\n|\z)"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: " ?" + found, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// The tag being typed at the caret, without its `#`, and its range with it. A `#` that starts a line may become a heading, so it needs a letter first.
    public static func unfinished(caret: Int, in text: String) -> (query: String, range: NSRange)? {
        let ns = text as NSString, line = ns.lineRange(for: NSRange(location: caret, length: 0))
        guard let match = typed.firstMatch(in: text, range: NSRange(location: line.location, length: caret - line.location)) else { return nil }
        if match.range.length == 1, match.range.location == line.location { return nil }
        if caret < ns.length, continues.firstMatch(in: text, options: .anchored, range: NSRange(location: caret, length: 1)) != nil { return nil }
        return (ns.substring(with: NSRange(location: match.range.location + 1, length: match.range.length - 1)), match.range)
    }
    private static let typed = try! NSRegularExpression(pattern: #"(?<![\w#&/\[(`])#(?:[A-Za-z][\w/-]*)?$"#)
    private static let continues = try! NSRegularExpression(pattern: #"[\w/-]"#)

    private static let any = try! NSRegularExpression(pattern: #"(?<![\w#&/\[(`])#([A-Za-z][\w/-]*)"#)
    static func all(in text: String) -> [String] {
        any.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { (text as NSString).substring(with: $0.range(at: 1)) }
    }
}

extension NoteStore {
    /// Tags that finish what is typed after a `#`: topics first, then the other tags, those in most notes first. Places are left out, since a note is moved with its own command.
    public func tagSuggestions(for typed: String, excluding file: String, limit: Int = 10) -> [(tag: String, detail: String)] {
        let typed = typed.lowercased()
        let topics = Topic.choices(typed: "", current: nil, topics: topics).compactMap { choice in choice.name.map { (name: $0, about: choice.detail) } }
            .filter { ($0.name.hasPrefix(typed) || ("topic/" + $0.name).hasPrefix(typed)) && "topic/" + $0.name != typed }
            .map { (tag: "#topic/" + $0.name, detail: $0.about) }
        guard !typed.isEmpty else { return Array(topics.prefix(limit)) }
        var used: [String: (name: String, count: Int)] = [:]
        for note in find("", order: .created) where note.file != file {
            for (key, name) in Dictionary(Tag.all(in: note.text).map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first }) where !key.hasPrefix("topic/") && !key.hasPrefix("place/") {
                used[key] = (used[key]?.name ?? name, (used[key]?.count ?? 0) + 1)
            }
        }
        // After a whole tag, Return starts a new line.
        let others = used[typed] != nil ? [] : used.filter { $0.key.hasPrefix(typed) }.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { (tag: "#" + $0.value.name, detail: Topic.notes($0.value.count)) }
        return Array((topics + others).prefix(limit))
    }
}
