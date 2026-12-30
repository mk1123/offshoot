import Foundation

public enum Author: String, Codable { case me, ai }

/// Text together with the passages in it that have other versions or are ghosted.
/// `text` is what the writer sees. Passages nest, and never overlap in part.
public struct Content: Equatable {
    public internal(set) var text: String
    /// By position, with an outer passage before the ones inside it.
    public internal(set) var spans: [Span]

    public init(_ text: String = "", spans: [Span] = []) { (self.text, self.spans) = (text, spans) }

    public var length: Int { (text as NSString).length }
}

public struct Span: Equatable {
    public enum Kind: Equatable {
        case variants(Variants)
        /// Faded text that the writer is trying the note without.
        case ghost(Author)
        /// Text that an AI added.
        case aiText
        /// Whole lines. Among the points, `numbers` name a point; in the note, they are the points a paragraph was written from.
        /// `isCrossed` is set when the writer crossed the point out by hand.
        case point(numbers: [Int], isCrossed: Bool)
        /// A whole line, with what is behind it.
        case thought(Thought)
    }

    public internal(set) var range: NSRange
    public internal(set) var kind: Kind

    public var variants: Variants? { if case .variants(let variants) = kind { variants } else { nil } }
    public var isGhost: Bool { if case .ghost = kind { true } else { false } }
}

/// The other versions of a passage. The version showing is the passage's own text, so it is not repeated here.
public struct Variants: Equatable {
    public internal(set) var before: [Version] = []
    /// Who wrote the version showing.
    public internal(set) var author: Author
    public internal(set) var after: [Version] = []

    public var showing: Int { before.count }
    public var count: Int { before.count + 1 + after.count }
}

public struct Version: Equatable {
    public internal(set) var content: Content
    public internal(set) var author: Author
}

extension Content {
    // MARK: Editing

    /// Replaces text and moves the passages along with it. `joining` is the passage being written, if any.
    mutating func replace(_ range: NSRange, with new: String, joining: NSRange? = nil) {
        spans = Self.moved(spans, replacing: range, in: text as NSString, with: new as NSString, joining: joining)
        text = (text as NSString).replacingCharacters(in: range, with: new)
    }

    /// Where passages end up after an edit.
    ///
    /// Typing inside a passage, or replacing all of it, keeps it. Deleting more than the whole passage removes it.
    /// Text typed directly after it joins it only when it continues its last word.
    /// The passage being written, `joining`, takes in everything typed at either end, and stays when it is empty.
    public static func moved(_ spans: [Span], replacing edit: NSRange, in old: NSString, with new: NSString, joining: NSRange? = nil) -> [Span] {
        let whole = edit, delta = new.length - edit.length
        func isWord(_ text: NSString, _ index: Int) -> Bool {
            guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        // Versions of whole lines take in what is typed at their edge. Passages around them then do too: if only some of those that share an edge moved, one inside would stick out.
        let place = whole.location
        let large = whole.length > 0 ? [] : spans.filter { span in
            (place == span.range.location || place == NSMaxRange(span.range)) && isLarge(span, in: old) && (!new.contains("\n") || isLong(span, in: old))
        }.map(\.range)
        return spans.compactMap { span in
            let (from, to) = (span.range.location, NSMaxRange(span.range))
            // The text system may report unchanged text beside the edit too, such as the line break after a list item. Outside the passage it does not count.
            var (start, end, head, tail) = (whole.location, NSMaxRange(whole), 0, new.length)
            if start <= from, end >= to {
                while end > to, tail > head, old.character(at: end - 1) == new.character(at: tail - 1) { end -= 1; tail -= 1 }
                while start < from, tail > head, old.character(at: start) == new.character(at: head) { start += 1; head += 1 }
            }
            let edit = NSRange(location: start, length: end - start), new = new.substring(with: NSRange(location: head, length: tail - head)) as NSString
            var next: (Int, Int)
            // Passages around the one being written grow with it when they share its edge.
            let written = joining.flatMap { contains(span.range, $0) ? $0 : nil }
            if whole.length == 0, large.contains(where: { contains(span.range, $0) && (place == from && from == $0.location || place == to && to == NSMaxRange($0)) }) {
                next = (from, to + delta)
            } else if let written, edit.length == 0, start == to && to == NSMaxRange(written) || start == from && from == written.location {
                next = (from, to + delta)
            } else if edit.length == 0 {
                let joins = start == to && (from == to || isWord(new, 0) && isWord(old, to - 1))
                next = from < start && start < to || joins ? (from, to + delta) : start <= from ? (from + delta, to + delta) : (from, to)
            } else if written == nil, from == to, start < from || end > to, start <= from, end >= to {
                return nil // the empty version of a passage, deleted along with a neighbour
            } else if end <= from {
                next = (from + delta, to + delta)
            } else if start >= to {
                next = (from, to)
            } else if start <= from, end >= to, (start, end) != (from, to) {
                return nil
            } else if start < from {
                next = (start + new.length, to + delta)
            } else if end > to {
                next = (from, start)
            } else {
                next = (from, to + delta)
            }
            if next.0 == next.1, span.variants == nil { return nil }
            var span = span
            span.range = NSRange(location: next.0, length: next.1 - next.0)
            return span
        }
    }

    /// Whether a passage has a version of several lines.
    private static func isLong(_ span: Span, in text: NSString) -> Bool {
        guard let variants = span.variants, NSMaxRange(span.range) <= text.length else { return false }
        return text.substring(with: span.range).contains("\n") || (variants.before + variants.after).contains { $0.content.text.contains("\n") }
    }

    /// Whether a passage with versions is whole lines of writing. What is typed at either end of it then belongs to it, also when it is no longer the one being written.
    private static func isLarge(_ span: Span, in text: NSString) -> Bool {
        guard let variants = span.variants, NSMaxRange(span.range) <= text.length else { return false }
        let from = span.range.location, to = NSMaxRange(span.range)
        guard from == 0 || text.character(at: from - 1) == 10, to == text.length || text.character(at: to) == 10 else { return false }
        return isLong(span, in: text) || ([text.substring(with: span.range)] + (variants.before + variants.after).map(\.content.text)).contains { $0.contains(" ") }
    }

    /// The first passage with versions that is all of the writing or several lines of it.
    public var largePassage: Int? { spans.firstIndex { $0.variants != nil && ($0.range == writingRange || Self.isLong($0, in: text as NSString)) } }

    /// Changes only the part of the text that differs, so passages elsewhere in it stay.
    mutating func change(_ range: NSRange, to new: String) {
        let old = (text as NSString).substring(with: range) as NSString
        let edit = Self.difference(old, new as NSString)
        guard edit.old.length > 0 || edit.new.length > 0 else { return }
        replace(NSRange(location: range.location + edit.old.location, length: edit.old.length), with: (new as NSString).substring(with: edit.new))
    }

    /// Whether two texts are the same. Comparing copies is about eight times as fast as `isEqual`, which reads the texts letter by letter when they are stored differently.
    public static func isSame(_ one: NSString, _ other: NSString) -> Bool {
        let length = one.length
        guard length == other.length else { return false }
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: 2 * length) { both in
            guard let first = both.baseAddress else { return true }
            let all = NSRange(location: 0, length: length)
            one.getCharacters(first, range: all)
            other.getCharacters(first + length, range: all)
            return memcmp(first, first + length, length * MemoryLayout<unichar>.stride) == 0
        }
    }

    /// The smallest single replacement that turns one text into the other.
    public static func difference(_ old: NSString, _ new: NSString) -> (old: NSRange, new: NSRange) {
        let most = min(old.length, new.length)
        var head = 0, tail = 0
        while head < most, old.character(at: head) == new.character(at: head) { head += 1 }
        while tail < most - head, old.character(at: old.length - 1 - tail) == new.character(at: new.length - 1 - tail) { tail += 1 }
        return (NSRange(location: head, length: old.length - head - tail), NSRange(location: head, length: new.length - head - tail))
    }

    // MARK: Passages

    /// The passages inside passage `index`. They directly follow it, so an emptied passage that starts
    /// the next passage is not mistaken for one of them.
    private func inside(_ index: Int) -> Range<Int> {
        let end = spans[(index + 1)...].firstIndex { !Self.contains(spans[index].range, $0.range) } ?? spans.count
        return index + 1..<end
    }

    /// The content of a range, with the passages that lie inside it.
    public func part(_ range: NSRange) -> Content {
        Content((text as NSString).substring(with: range),
                spans: spans.filter { Self.contains(range, $0.range) }.map { $0.shifted(-range.location) })
    }

    /// What is in passage `index`, without the passage itself.
    func content(of index: Int) -> Content {
        let range = spans[index].range
        return Content((text as NSString).substring(with: range), spans: spans[inside(index)].map { $0.shifted(-range.location) })
    }

    /// Replaces everything in passage `index`. The passage itself and the ones around it stay.
    mutating func fill(_ index: Int, with content: Content) {
        let range = spans[index].range
        let delta = content.length - range.length
        let replaced = inside(index)
        text = (text as NSString).replacingCharacters(in: range, with: content.text)
        var next: [Span] = []
        for (offset, var span) in spans.enumerated() {
            if offset <= index, Self.contains(span.range, range) { span.range.length += delta }
            else if replaced.contains(offset) { continue }
            else if span.range.location >= NSMaxRange(range) { span.range.location += delta }
            next.append(span)
            if offset == index { next += content.spans.map { $0.shifted(range.location) } }
        }
        spans = next
    }

    /// Replaces text with other content, keeping the passages in it.
    mutating func insert(_ content: Content, replacing range: NSRange) {
        replace(range, with: content.text)
        // Outer passages come first, so inserting in reverse keeps the order of passages with equal ranges.
        for span in content.spans.reversed() { _ = insert(span.kind, at: span.shifted(range.location).range) }
    }

    /// Adds a passage, first widening it so that it does not cut through another one.
    mutating func insert(_ kind: Span.Kind, at range: NSRange) -> Int {
        let range = widened(range)
        let index = spans.firstIndex { $0.range.location > range.location || $0.range.location == range.location && $0.range.length <= range.length } ?? spans.count
        spans.insert(Span(range: range, kind: kind), at: index)
        return index
    }

    public func widened(_ range: NSRange) -> NSRange {
        var range = range
        while let crossing = spans.first(where: { span in
            NSIntersectionRange(span.range, range).length > 0 && !Self.contains(range, span.range) && !Self.contains(span.range, range)
        }) { range = NSUnionRange(range, crossing.range) }
        return range
    }

    static func contains(_ outer: NSRange, _ inner: NSRange) -> Bool {
        inner.location >= outer.location && NSMaxRange(inner) <= NSMaxRange(outer)
    }

    /// The innermost passage at the caret, or around the selection, that passes the test.
    public func span(at selection: NSRange, where test: (Span) -> Bool) -> Int? {
        spans.lastIndex { Self.contains($0.range, selection) && test($0) }
    }

    /// The text of every version of a passage, in order.
    public func versions(of index: Int) -> [Version] {
        guard let variants = spans[index].variants else { return [] }
        return variants.before + [Version(content: content(of: index), author: variants.author)] + variants.after
    }

    /// One of the versions of passage `index`.
    public func version(_ number: Int, of index: Int) -> Version? {
        guard let variants = spans[index].variants, (0..<variants.count).contains(number) else { return nil }
        if number == variants.showing { return Version(content: content(of: index), author: variants.author) }
        return number < variants.showing ? variants.before[number] : variants.after[number - variants.showing - 1]
    }

    /// The text without its ghosted passages, for export.
    public var withoutGhosts: String {
        let text = NSMutableString(string: self.text)
        for span in spans.reversed() where span.isGhost && !spans.contains(where: { $0.isGhost && $0 != span && Self.contains($0.range, span.range) }) {
            var range = span.range
            // One of the two spaces around a removed sentence goes too.
            if range.location > 0, text.character(at: range.location - 1) == 32,
               NSMaxRange(range) == text.length || [32, 10].contains(text.character(at: NSMaxRange(range))) {
                range = NSRange(location: range.location - 1, length: range.length + 1)
            }
            text.deleteCharacters(in: range)
        }
        return text as String
    }

    /// Points links at a new title, in every version.
    mutating func relink(_ isOld: (String) -> Bool, to target: String) {
        for link in Links.all(in: text).reversed() where isOld(link.target) { replace(link.targetRange, with: target) }
        for index in spans.indices {
            guard case .variants(var variants) = spans[index].kind else { continue }
            for i in variants.before.indices { variants.before[i].content.relink(isOld, to: target) }
            for i in variants.after.indices { variants.after[i].content.relink(isOld, to: target) }
            spans[index].kind = .variants(variants)
        }
        changeThoughts { thought in
            thought.behind = thought.behind.map { if case .thought(let note, let id) = $0, isOld(note) { .thought(note: target, id: id) } else { $0 } }
        }
    }

    /// The text showing, followed by the versions that are not and by what is behind its thoughts.
    var everything: String {
        ([text] + spans.compactMap(\.thought).flatMap(\.behind).map(\.words) + spans.compactMap(\.variants).flatMap { $0.before + $0.after }.map(\.content.everything)).joined(separator: "\n")
    }
}

extension Span {
    func shifted(_ offset: Int) -> Span { Span(range: NSRange(location: range.location + offset, length: range.length), kind: kind) }
}

/// The word, sentence or paragraph around a place in the text.
public enum Passage: CaseIterable {
    case word, sentence, paragraph

    private static let marker = try! NSRegularExpression(pattern: #"^\s*(?:#{1,6} +|> ?|(?:[-*+]|\d+\.) +(?:\[[ xX]\] +)?)?"#)

    public func range(around selection: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        var line = ns.lineRange(for: NSRange(location: min(selection.location, ns.length), length: 0))
        while line.length > 0, [10, 13, 32].contains(ns.character(at: NSMaxRange(line) - 1)) { line.length -= 1 }
        let prefix = Self.marker.firstMatch(in: text, options: [], range: line)?.range.length ?? 0
        line = NSRange(location: line.location + prefix, length: line.length - prefix)
        guard line.length > 0 else { return nil }
        let options: NSString.EnumerationOptions
        switch self {
        case .paragraph: return line
        case .sentence: options = .bySentences
        case .word: options = .byWords
        }
        var found: NSRange?
        ns.enumerateSubstrings(in: line, options: [options, .substringNotRequired]) { _, range, _, stop in
            if range.location <= max(selection.location, line.location) { found = range } else { stop.pointee = true }
        }
        guard var range = found else { return nil }
        if self == .word, selection.location > NSMaxRange(range) { return nil }
        while range.length > 0, ns.character(at: NSMaxRange(range) - 1) == 32 { range.length -= 1 }
        return range
    }
}
