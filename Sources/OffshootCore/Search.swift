import Foundation

/// A search such as `#literature (writing OR productivity) !work "exact words"`. Words next to each other must all match.
public indirect enum Search {
    case term([UInt8])
    case not(Search)
    case all([Search])
    case any([Search])

    public init(_ text: String) {
        var parser = Parser(tokens: Self.tokens(text))
        self = parser.parse()
    }

    static func contains(_ text: [UInt8], _ part: [UInt8]) -> Bool {
        guard !part.isEmpty else { return true }
        return text.withUnsafeBytes { text in part.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress!, $0.count) != nil } }
    }

    func matches(_ text: [UInt8]) -> Bool {
        switch self {
        case .term(let bytes): return Self.contains(text, bytes)
        case .not(let search): return !search.matches(text)
        case .all(let parts): return parts.allSatisfy { $0.matches(text) }
        case .any(let parts): return parts.contains { $0.matches(text) }
        }
    }

    /// Whether the words searched for start words of the text. One or two letters must be a whole word, because they start too many.
    func matchesWords(_ text: [UInt8]) -> Bool {
        switch self {
        case .term(let bytes): return Self.containsWord(text, bytes)
        case .not(let search): return !search.matches(text)
        case .all(let parts): return parts.allSatisfy { $0.matchesWords(text) }
        case .any(let parts): return parts.contains { $0.matchesWords(text) }
        }
    }

    private static func containsWord(_ text: [UInt8], _ part: [UInt8]) -> Bool {
        guard let first = part.first else { return true }
        func isLetter(_ byte: UInt8) -> Bool { byte >= 128 || (48...57).contains(byte) || (97...122).contains(byte) }
        guard isLetter(first) else { return contains(text, part) }
        return text.withUnsafeBytes { text in part.withUnsafeBytes { part in
            var start = 0
            while let found = memmem(text.baseAddress! + start, text.count - start, part.baseAddress!, part.count) {
                let place = text.baseAddress!.distance(to: UnsafeRawPointer(found)), end = place + part.count
                if place == 0 || !isLetter(text[place - 1]), part.count > 2 || end == text.count || !isLetter(text[end]) { return true }
                start = place + 1
            }
            return false
        } }
    }

    /// The word that keeps a search to notes on the website.
    public static let published = "is:published"

    /// The search without that word, and whether it was there.
    static func takingPublished(from text: String) -> (rest: String, isPublished: Bool) {
        let words = text.split(whereSeparator: \.isWhitespace), rest = words.filter { $0.lowercased() != published }
        return rest.count == words.count ? (text, false) : (rest.joined(separator: " "), true)
    }

    /// The words to highlight in a matching note.
    public var words: [String] {
        switch self {
        case .term(let bytes): return [String(decoding: bytes, as: UTF8.self)]
        case .not: return []
        case .all(let parts), .any(let parts): return parts.flatMap(\.words)
        }
    }

    /// Whether the text could be the title of a new note, as opposed to a search for tags or a combination.
    public static func couldBeTitle(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("#"), !text.hasPrefix("[["), !text.contains(" #"), !text.hasPrefix("\""), !text.hasPrefix("!"), !text.hasPrefix("("),
              text.range(of: #"^\d{4,}$|\b(AND|OR|NOT)\b"#, options: .regularExpression) == nil else { return false }
        return !Note.clean(text).isEmpty && !takingPublished(from: text).isPublished
    }

    private enum Token: Equatable { case word(String), and, or, not, open, close }

    private static func tokens(_ text: String) -> [Token] {
        var tokens: [Token] = [], word = "", isQuoted = false, isEscaped = false, wasQuoted = false
        func flush() {
            defer { word = ""; wasQuoted = false }
            guard !word.isEmpty else { return }
            switch (wasQuoted, word) {
            case (false, "AND"): tokens.append(.and)
            case (false, "OR"): tokens.append(.or)
            case (false, "NOT"): tokens.append(.not)
            default: tokens.append(.word(word))
            }
        }
        for character in text {
            if isEscaped { word.append(character); isEscaped = false; wasQuoted = true }
            else if character == "\\" { isEscaped = true }
            else if character == "\"" { isQuoted.toggle(); if !isQuoted { wasQuoted = true; flush() } }
            else if isQuoted { word.append(character); wasQuoted = true }
            else if character.isWhitespace { flush() }
            else if character == "(" || character == ")" { flush(); tokens.append(character == "(" ? .open : .close) }
            else if character == "!", word.isEmpty { tokens.append(.not) }
            else { word.append(character) }
        }
        flush()
        return tokens
    }

    /// Accepts half-typed searches: an operator without its other side is ignored.
    private struct Parser {
        var tokens: [Token]
        var index = 0

        mutating func parse() -> Search {
            var parts: [Search] = []
            while index < tokens.count {
                parts.append(any())
                index += 1 // a stray closing bracket
            }
            return parts.count == 1 ? parts[0] : .all(parts)
        }

        private mutating func any() -> Search {
            var options: [Search] = []
            while true {
                let part = all()
                if case .all(let items) = part, items.isEmpty {} else { options.append(part) }
                guard index < tokens.count, tokens[index] == .or else { break }
                index += 1
            }
            return options.count == 1 ? options[0] : options.isEmpty ? .all([]) : .any(options)
        }

        private mutating func all() -> Search {
            var parts: [Search] = []
            while index < tokens.count, tokens[index] != .or, tokens[index] != .close {
                if let part = one() { parts.append(part) }
            }
            return parts.count == 1 ? parts[0] : .all(parts)
        }

        private mutating func one() -> Search? {
            guard index < tokens.count else { return nil }
            let token = tokens[index]
            switch token {
            case .word(let word): index += 1; return .term(Note.fold(word))
            case .not: index += 1; return one().map { .not($0) }
            case .open:
                index += 1
                let group = any()
                if index < tokens.count { index += 1 }
                return group
            case .and: index += 1; return nil
            case .or, .close: return nil
            }
        }
    }
}
