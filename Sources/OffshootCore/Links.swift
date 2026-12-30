import Foundation

/// A `[[Name]]` link inside a note.
public struct Link: Equatable {
    /// Range of the whole link, brackets included.
    public let range: NSRange
    public let target: String

    public var targetRange: NSRange { NSRange(location: range.location + 2, length: range.length - 4) }
}

public enum Links {
    private static let pattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]+)\]\]"#)

    public static func all(in text: String, range: NSRange? = nil) -> [Link] {
        let ns = text as NSString
        return pattern.matches(in: text, range: range ?? NSRange(location: 0, length: ns.length)).map {
            Link(range: $0.range, target: ns.substring(with: $0.range(at: 1)))
        }
    }

    /// The link the caret is inside or directly after.
    public static func at(caret: Int, in text: String) -> Link? {
        let line = (text as NSString).lineRange(for: NSRange(location: caret, length: 0))
        return all(in: text, range: line).first { caret > $0.range.location && caret <= NSMaxRange($0.range) }
    }

    /// The text typed after an unclosed `[[` on the caret's line, and its range.
    public static func unfinished(caret: Int, in text: String) -> (query: String, range: NSRange)? {
        let ns = text as NSString
        let start = ns.lineRange(for: NSRange(location: caret, length: 0)).location
        let before = NSRange(location: start, length: caret - start)
        let open = ns.range(of: "[[", options: .backwards, range: before)
        guard open.location != NSNotFound else { return nil }
        let range = NSRange(location: NSMaxRange(open), length: caret - NSMaxRange(open))
        let query = ns.substring(with: range)
        guard !query.contains("["), !query.contains("]") else { return nil }
        return (query, range)
    }
}
