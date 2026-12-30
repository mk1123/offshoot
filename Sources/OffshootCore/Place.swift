import Foundation

/// What a note is for. Its `#place/…` tag says so, and a note without one is in the journal.
/// The app writes the tag, so words in it are not found by a search and do not show in previews.
public enum Place: String, CaseIterable, Sendable {
    case journal, reading, ideas, essays, lists

    public var title: String { rawValue.capitalized }
    public var about: String {
        switch self {
        case .journal: "a day or a time in your life"
        case .reading: "one source, and what you thought of it"
        case .ideas: "one thought, in a sentence or two"
        case .essays: "several thoughts you’re putting together"
        case .lists: "things to look up or add to"
        }
    }
    /// The key that chooses it when a note is moved.
    public var key: String { String(rawValue.prefix(1)) }
    /// The place whose notes the list shows, from what was kept of the last choice.
    public static func shown(_ saved: String?) -> Place { saved.flatMap { Place(rawValue: $0) } ?? .journal }
    private var tag: String? { self == .journal ? nil : "#place/" + rawValue }

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\w#&/\[(`])#place/(reading|ideas|essays|lists)(?![\w/-])"#, options: .caseInsensitive)
    private static func matches(_ text: String) -> [NSTextCheckingResult] { pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) }

    static func of(_ text: String) -> Place {
        guard (text as NSString).range(of: "#place/", options: [.caseInsensitive, .literal]).location != NSNotFound else { return .journal }
        return matches(text).first.flatMap { Place(rawValue: (text as NSString).substring(with: $0.range(at: 1)).lowercased()) } ?? .journal
    }

    /// The place a tag stands for.
    public init?(tag: String) {
        guard let match = Self.matches(tag).first, match.range.length == (tag as NSString).length else { return nil }
        self = Self.of(tag)
    }

    static func removed(from text: String) -> String {
        Set(matches(text).map { (text as NSString).substring(with: $0.range) }).reduce(text) { Tag.removed($1, from: $0) }
    }

    /// The text of a note that is moved here.
    func set(in text: String) -> String {
        guard let tag else { return Self.removed(from: text) }
        guard let first = Self.matches(text).first else {
            // With only a title so far, the empty lines under it stay above the tag, for the writing.
            if let title = Markdown.headingText(of: text), title.length > 0 {
                let rest = (text as NSString).substring(from: NSMaxRange(title))
                if rest.hasPrefix("\n\n"), rest.allSatisfy(\.isWhitespace) { return text + "\n\n" + tag }
            }
            return Tag.placed(tag, in: text)
        }
        let ns = text as NSString, end = NSMaxRange(first.range)
        return ns.substring(to: first.range.location) + tag + Self.removed(from: ns.substring(from: end))
    }

    /// Where writing goes on at the end of a note: above its last line when that holds the place, since words typed after the tag would become part of it.
    public static func writingEnd(of text: String) -> Int {
        let ns = text as NSString
        guard let line = Tag.lines(text).last, !matches(ns.substring(with: line.range)).isEmpty,
              ns.substring(from: NSMaxRange(line.range)).allSatisfy(\.isWhitespace) else { return ns.length }
        func trimmed(_ end: Int) -> Int {
            var end = end
            while end > 0, [9, 10, 13, 32].contains(ns.character(at: end - 1)) { end -= 1 }
            return end
        }
        var end = trimmed(line.range.location)
        let last = ns.lineRange(for: NSRange(location: max(0, end - 1), length: 0))
        if last.location > 0, ns.substring(with: last).trimmingCharacters(in: .whitespacesAndNewlines) == "---" { end = trimmed(last.location) }
        let start = Markdown.bodyStart(of: text)
        return start < line.range.location ? max(start, end) : end
    }

    /// Takes `#place/ideas` out of a search, which then looks only there.
    static func taking(from query: String) -> (words: String, place: Place?) {
        let words = query.split(separator: " ", omittingEmptySubsequences: false)
        guard let found = words.firstIndex(where: { Place(tag: String($0)) != nil }) else { return (query, nil) }
        return (words.enumerated().filter { $0.offset != found }.map(\.element).joined(separator: " "), Place(tag: String(words[found])))
    }
}

/// What the note list shows without a search: one place, or all the notes.
public enum Listing: Hashable, CaseIterable {
    case place(Place), all

    public static var allCases: [Listing] { Place.allCases.map(Listing.place) + [.all] }
    public init?(rawValue: String) {
        if rawValue == "all" { self = .all } else if let place = Place(rawValue: rawValue) { self = .place(place) } else { return nil }
    }
    public var rawValue: String { place?.rawValue ?? "all" }
    public var place: Place? { if case .place(let place) = self { place } else { nil } }
    public var title: String { place?.title ?? "All Notes" }
    public var about: String { place?.about ?? "the notes of every place" }
}

extension NoteStore {
    /// What the list shows without a search: the notes in a place, pinned ones first.
    public func listed(in place: Place, order: NoteOrder) -> [Note] { listed("", order: order).filter { $0.place == place } }

    /// Moves a note. That is no edit of what it says: its date stays, and undoing writing does not move it back. Returns the note's file name.
    @discardableResult
    public func move(_ file: String, to place: Place) throws -> String {
        guard let note = note(file), note.place != place else { return file }
        let wasUnused = note.isUnused
        let new = try change(file, as: nil, keepsDate: true) { Self.move(&$0, to: place) }
        amend(new) {
            $0.history.update { Self.move(&$0, to: place) }
            if wasUnused { $0.draft = $0.text } // still a note that nothing was written in
        }
        return new
    }

    private static func move(_ page: inout Page, to place: Place) {
        page.body.change(NSRange(location: 0, length: page.body.length), to: place.set(in: page.body.text))
    }
}
