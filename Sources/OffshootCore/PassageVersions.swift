import Foundation

/// The versions of one passage while the writer chooses between them, or writes a new one in the note.
/// It holds no text: `content` reads the note, and `run` carries out a command on it and returns where the passage now is.
public final class PassageVersions {
    /// A new version being written: its place among the versions, and that of the one it was copied from.
    public struct Writing { public let source: Int; let version: Int }

    public let part: Part
    public private(set) var range: NSRange
    public private(set) var writing: Writing?
    /// What the writer chose. Wider levels are found around it.
    private var chosen: NSRange
    private let content: () -> Content
    private let run: (Command) -> NSRange?

    /// Takes the selection as it is. With only a caret, takes the passage with versions there, or the word.
    public init?(selection: NSRange, part: Part, content: @escaping () -> Content, run: @escaping (Command) -> NSRange?) {
        let now = content()
        let found = selection.length > 0 ? Self.trimmed(selection, in: now.text)
            : now.span(at: selection, where: { $0.variants != nil }).map { now.spans[$0].range }
                ?? Passage.allCases.lazy.compactMap { $0.range(around: selection, in: now.text) }.first
        guard let found else { return nil }
        range = now.widened(found)
        chosen = range
        (self.part, self.content, self.run) = (part, content, run)
    }

    private static func trimmed(_ range: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return nil }
        var (start, end) = (range.location, NSMaxRange(range))
        func isSpace(_ index: Int) -> Bool { [9, 10, 13, 32].contains(ns.character(at: index)) }
        while end > start, isSpace(end - 1) { end -= 1 }
        while start < end, isSpace(start) { start += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    // MARK: Which text

    /// What the writer chose, then the sentence and paragraph around it when they are longer.
    public var levels: [(title: String, range: NSRange)] {
        let now = content(), start = NSRange(location: chosen.location, length: 0)
        let named = zip(["Word", "Sentence", "Paragraph"], Passage.allCases).compactMap { title, passage in
            passage.range(around: start, in: now.text).map { (title: title, range: now.widened($0)) }
        }
        var levels = [(title: named.first { $0.range == chosen }?.title ?? "Selection", range: chosen)]
        for wider in named where wider.title != "Word" && wider.range.length > levels.last!.range.length && Content.contains(wider.range, levels.last!.range) { levels.append(wider) }
        return levels
    }

    public var level: Int { levels.firstIndex { $0.range == range } ?? 0 }

    public func choose(level: Int) {
        let levels = levels
        if levels.indices.contains(level) { range = levels[level].range }
    }

    // MARK: Which version

    private var index: Int? { content().spans.lastIndex { $0.range == range && $0.variants != nil } }

    /// Every wording, in order. Text without other versions has one.
    public var versions: [Version] {
        let now = content()
        guard NSMaxRange(range) <= now.length else { return [] }
        return index.map(now.versions) ?? [Version(content: now.part(range), author: .me)]
    }

    public var showing: Int { index.flatMap { content().spans[$0].variants?.showing } ?? 0 }

    @discardableResult
    private func perform(_ command: Command) -> Bool {
        guard let new = run(command) else { return false }
        // The text may have changed, so what was chosen inside it may be gone.
        (range, chosen) = (new, new)
        return true
    }

    public func show(_ version: Int) {
        if let index, version != showing { perform(.showVersion(part: part, passage: index, version: version)) }
    }

    public func remove(_ version: Int) {
        if let index, versions.count > 1 { perform(.removeVersion(part: part, passage: index, version: version)) }
    }

    // MARK: Writing a new one

    /// Keeps the current wording and shows a copy of it, to be edited in the note.
    @discardableResult
    public func write() -> Bool {
        writing = Writing(source: showing, version: versions.count)
        if perform(.newVersion(part: part, range: range)) { return true }
        writing = nil
        return false
    }

    /// Follows an edit made in the note. `writing` ends when the edit removed the passage.
    public func follow(_ edit: NSRange, in old: String, with new: String) {
        let own = Span(range: range, kind: .variants(Variants(author: .me)))
        guard let moved = Content.moved([own], replacing: edit, in: old as NSString, with: new as NSString, joining: range).first else { writing = nil; return }
        (range, chosen) = (moved.range, moved.range)
    }

    /// Follows undo, redo or a change from another device.
    public func follow(changeFrom old: String) {
        let new = content().text as NSString, edit = Content.difference(old as NSString, new)
        if edit.old.length > 0 || edit.new.length > 0 { follow(edit.old, in: old, with: new.substring(with: edit.new)) }
        if let writing, index == nil || versions.count != writing.version + 1 || showing != writing.version { self.writing = nil }
    }

    /// Keeps the new version, unless it is empty or says the same as the one it was copied from.
    public func finish() {
        guard let writing else { return }
        let versions = versions
        if versions.count == writing.version + 1, versions[writing.version].content.text.allSatisfy(\.isWhitespace) || versions[writing.version].content == versions[writing.source].content { discard(writing) }
        self.writing = nil
    }

    /// Drops the new version and shows the one it was copied from.
    public func cancel() {
        if let writing { discard(writing) }
        writing = nil
    }

    private func discard(_ writing: Writing) {
        show(writing.source)
        remove(writing.version)
    }
}
