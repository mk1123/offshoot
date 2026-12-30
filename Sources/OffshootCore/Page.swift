import Foundation

/// `points` is what a note is being written from. It is shown to the left of the note.
public enum Part: String, Codable { case body, overflow, points }

/// Everything in a note: its text, the writing set aside from it, and what it is being written from.
public struct Page: Equatable {
    public internal(set) var body: Content
    public internal(set) var overflow: Content

    /// The points the note is written from, then each earlier draft. Empty for most notes.
    public internal(set) var rounds: [Content] = []
    /// Which of the rounds is shown.
    public internal(set) var showing = 0

    /// Passages that nothing was written about yet.
    public internal(set) var loose: [Support] = []

    public init(body: Content = Content(), overflow: Content = Content(), rounds: [Content] = [], showing: Int? = nil) {
        (self.body, self.overflow, self.rounds, self.showing) = (body, overflow, rounds, showing ?? max(0, rounds.count - 1))
    }

    public subscript(part: Part) -> Content {
        get {
            switch part {
            case .body: body
            case .overflow: overflow
            case .points: rounds.indices.contains(showing) ? rounds[showing] : Content()
            }
        }
        set {
            switch part {
            case .body: body = newValue
            case .overflow: overflow = newValue
            case .points: if rounds.indices.contains(showing) { rounds[showing] = newValue }
            }
        }
    }

    /// Whether the page has anything that ordinary Markdown cannot hold.
    var isPlain: Bool { body.spans.isEmpty && overflow.text.isEmpty && rounds.isEmpty && loose.isEmpty }

    /// Every wording in the note, for searching.
    var everything: String { (([body, overflow] + rounds).map(\.everything) + loose.map(\.words)).joined(separator: "\n") }
}

/// Everything that can be done to a passage. The app's shortcuts and any AI go through these.
/// Passages are named by their index in `Content.spans`.
public enum Command: Codable, Equatable {
    /// Adds a version to the passage at a range, starting the passage if there is none.
    case addVersion(part: Part, range: NSRange, text: String)
    /// Keeps what a passage says as one version, and shows a copy of it as another.
    case newVersion(part: Part, range: NSRange)
    case showVersion(part: Part, passage: Int, version: Int)
    /// Rewrites a version. An AI's version becomes the writer's own once rewritten.
    case editVersion(part: Part, passage: Int, version: Int, text: String)
    case removeVersion(part: Part, passage: Int, version: Int)
    /// Keeps the version showing and drops the others.
    case settle(part: Part, passage: Int)
    case ghost(part: Part, range: NSRange)
    case unghost(part: Part, passage: Int)
    /// Moves text from the note to the end of its overflow.
    case setAside(range: NSRange)
    /// Moves text from the overflow into the note.
    case bringBack(range: NSRange, to: Int)
    case addToOverflow(text: String)

    /// An AI may add things for the writer to look at. It may not change what the note says.
    var isAllowedForAI: Bool {
        switch self {
        case .addVersion, .ghost, .addToOverflow: true
        case .newVersion, .showVersion, .editVersion, .removeVersion, .settle, .unghost, .setAside, .bringBack: false
        }
    }
}

public enum Refusal: Error, Equatable { case notAllowedForAI, noSuchPassage, noSuchVersion, noSuchText }

extension Page {
    /// Carries out a command. Returns the passage or text it concerned, where it now is.
    @discardableResult
    public mutating func perform(_ command: Command, by author: Author) throws -> NSRange {
        if author == .ai, !command.isAllowedForAI { throw Refusal.notAllowedForAI }
        switch command {
        case .addVersion(let part, let range, let text):
            try check(range, in: part)
            let index = passage(at: range, in: part)
            try edit(part, index) { $0.after.append(Version(content: Content(text), author: author)) }
            return self[part].spans[index].range

        case .newVersion(let part, let range):
            try check(range, in: part)
            let index = passage(at: range, in: part)
            let copy = Version(content: self[part].content(of: index), author: author)
            try edit(part, index) { $0.after.append(copy) }
            return try perform(.showVersion(part: part, passage: index, version: self[part].versions(of: index).count - 1), by: author)

        case .showVersion(let part, let index, let version):
            let versions = try versions(part, index, including: version)
            guard version != self[part].spans[index].variants?.showing else { return self[part].spans[index].range }
            self[part].fill(index, with: versions[version].content)
            try edit(part, index) {
                $0 = Variants(before: Array(versions[..<version]), author: versions[version].author, after: Array(versions[(version + 1)...]))
            }
            return self[part].spans[index].range

        case .editVersion(let part, let index, let version, let text):
            let versions = try versions(part, index, including: version)
            guard versions[version].content.text != text else { return self[part].spans[index].range }
            let showing = self[part].spans[index].variants!.showing
            if version == showing {
                var content = versions[version].content
                content.change(NSRange(location: 0, length: content.length), to: text)
                self[part].fill(index, with: content)
                try edit(part, index) { $0.author = author }
            } else {
                var changed = versions[version]
                changed.content.change(NSRange(location: 0, length: changed.content.length), to: text)
                changed.author = author
                try edit(part, index) { if version < showing { $0.before[version] = changed } else { $0.after[version - showing - 1] = changed } }
            }
            return self[part].spans[index].range

        case .removeVersion(let part, let index, let version):
            let versions = try versions(part, index, including: version)
            guard versions.count > 1 else { throw Refusal.noSuchVersion }
            let showing = self[part].spans[index].variants!.showing
            if version == showing { try perform(.showVersion(part: part, passage: index, version: version == 0 ? 1 : version - 1), by: .me) }
            let now = self[part].spans[index].variants!.showing
            try edit(part, index) { if version < now { $0.before.remove(at: version) } else { $0.after.remove(at: version - now - 1) } }
            let range = self[part].spans[index].range
            if self[part].spans[index].variants!.count == 1 { self[part].spans.remove(at: index) }
            return range

        case .settle(let part, let index):
            _ = try versions(part, index, including: 0)
            return self[part].spans.remove(at: index).range

        case .ghost(let part, let range):
            try check(range, in: part)
            let range = self[part].widened(range)
            self[part].spans.removeAll { $0.isGhost && Content.contains(range, $0.range) }
            _ = self[part].insert(.ghost(author), at: range)
            return range

        case .unghost(let part, let index):
            guard self[part].spans.indices.contains(index), self[part].spans[index].isGhost else { throw Refusal.noSuchPassage }
            return self[part].spans.remove(at: index).range

        case .setAside(let range):
            try check(range, in: .body)
            let range = body.widened(range)
            let moved = take(range, from: .body)
            return append(moved)

        case .bringBack(let range, let place):
            try check(range, in: .overflow)
            guard place >= 0, place <= body.length else { throw Refusal.noSuchText }
            var moved = take(overflow.widened(range), from: .overflow)
            let ns = body.text as NSString
            let length = moved.length
            var start = place
            let isLine = moved.text.contains(where: \.isNewline)
            // Words do not run into the text around them.
            if !isLine, place < ns.length, CharacterSet.alphanumerics.contains(Unicode.Scalar(ns.character(at: place)) ?? " ") {
                moved.replace(NSRange(location: moved.length, length: 0), with: " ")
            }
            if !isLine, place > 0, ![10, 32].contains(ns.character(at: place - 1)) {
                body.replace(NSRange(location: place, length: 0), with: " ")
                start += 1
            }
            body.insert(moved, replacing: NSRange(location: start, length: 0))
            return NSRange(location: start, length: length)

        case .addToOverflow(let text):
            var content = Content(text)
            if author == .ai, content.length > 0 { _ = content.insert(.aiText, at: NSRange(location: 0, length: content.length)) }
            return append(content)
        }
    }

    /// The passage with versions at a range, made if there is none.
    private mutating func passage(at range: NSRange, in part: Part) -> Int {
        self[part].spans.lastIndex { $0.range == range && $0.variants != nil } ?? self[part].insert(.variants(Variants(author: .me)), at: range)
    }

    private func check(_ range: NSRange, in part: Part) throws {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= self[part].length else { throw Refusal.noSuchText }
    }

    private func versions(_ part: Part, _ index: Int, including version: Int) throws -> [Version] {
        guard self[part].spans.indices.contains(index), self[part].spans[index].variants != nil else { throw Refusal.noSuchPassage }
        let versions = self[part].versions(of: index)
        guard versions.indices.contains(version) else { throw Refusal.noSuchVersion }
        return versions
    }

    private mutating func edit(_ part: Part, _ index: Int, _ change: (inout Variants) -> Void) throws {
        guard case .variants(var variants) = self[part].spans[index].kind else { throw Refusal.noSuchPassage }
        change(&variants)
        self[part].spans[index].kind = .variants(variants)
    }

    /// Removes text and closes the gap: one space goes with a sentence, and the blank line with a paragraph.
    private mutating func take(_ range: NSRange, from part: Part) -> Content {
        let content = self[part].part(range)
        let ns = self[part].text as NSString
        var gap = range
        let atStart = range.location == 0 || ns.character(at: range.location - 1) == 10
        let atEnd = NSMaxRange(range) == ns.length || ns.character(at: NSMaxRange(range)) == 10
        if atStart, atEnd {
            while NSMaxRange(gap) < ns.length, gap.length < range.length + 2, ns.character(at: NSMaxRange(gap)) == 10 { gap.length += 1 }
        } else if atStart, ns.character(at: NSMaxRange(gap)) == 32 {
            gap.length += 1
        } else if !atStart, ns.character(at: gap.location - 1) == 32, atEnd || ns.character(at: NSMaxRange(gap)) == 32 {
            gap = NSRange(location: gap.location - 1, length: gap.length + 1)
        }
        self[part].spans.removeAll { Content.contains(range, $0.range) }
        self[part].replace(gap, with: "")
        return content
    }

    private mutating func append(_ content: Content) -> NSRange {
        while overflow.text.last?.isNewline == true { overflow.replace(NSRange(location: overflow.length - 1, length: 1), with: "") }
        if !overflow.text.isEmpty { overflow.replace(NSRange(location: overflow.length, length: 0), with: "\n\n") }
        let place = overflow.length
        overflow.text += content.text
        overflow.spans += content.spans.map { $0.shifted(place) }
        return NSRange(location: place, length: content.length)
    }
}
