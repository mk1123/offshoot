import Foundation

// Writing a new version of a note from what is on its left: points at first, then each earlier draft. A point is one line.

extension Content {
    /// The points in a range, or on the line at a caret: whole lines without their line breaks, leaving out empty ones.
    func lines(touching range: NSRange) -> [NSRange] {
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return [] }
        // A selection that ends at the start of a line does not take that line in.
        let range = range.length > 0 && ns.character(at: NSMaxRange(range) - 1) == 10 ? NSRange(location: range.location, length: range.length - 1) : range
        let whole = ns.lineRange(for: range)
        var found: [NSRange] = [], start = whole.location
        repeat {
            var next = 0, end = 0
            ns.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: start, length: 0))
            let line = NSRange(location: start, length: end - start)
            if !ns.substring(with: line).allSatisfy(\.isWhitespace) { found.append(line) }
            guard next > start else { break }
            start = next
        } while start < NSMaxRange(whole)
        return found
    }

    /// The numbers used by points here.
    public var numbers: Set<Int> { Set(spans.flatMap { span -> [Int] in if case .point(let numbers, _) = span.kind { numbers } else { [] } }) }

    /// The points that lie in or around a range, with their numbers.
    public func numbers(at range: NSRange) -> Set<Int> {
        Set(spans.filter { $0.range.location <= NSMaxRange(range) && NSMaxRange($0.range) >= range.location }.flatMap { span -> [Int] in if case .point(let numbers, _) = span.kind { numbers } else { [] } })
    }

    /// Where the points with any of these numbers are.
    public func ranges(of wanted: Set<Int>) -> [NSRange] {
        spans.compactMap { span in if case .point(let numbers, _) = span.kind, !wanted.isDisjoint(with: numbers) { span.range } else { nil } }
    }

    /// Keeps each point on whole lines after an edit, and joins points that came onto one line.
    mutating func settlePoints() {
        var points: [(range: NSRange, numbers: [Int], isCrossed: Bool)] = []
        for span in spans {
            guard case .point(let numbers, let isCrossed) = span.kind, let first = lines(touching: span.range).first, let last = lines(touching: span.range).last else { continue }
            let range = NSUnionRange(first, last)
            if let index = points.firstIndex(where: { NSIntersectionRange($0.range, range).length > 0 }) {
                points[index] = (NSUnionRange(points[index].range, range), points[index].numbers + numbers.filter { !points[index].numbers.contains($0) }, points[index].isCrossed || isCrossed)
            } else { points.append((range, numbers, isCrossed)) }
        }
        let old = spans
        spans.removeAll { if case .point = $0.kind { true } else { false } }
        guard spans.count != old.count else { return }
        for point in points where !point.numbers.isEmpty || point.isCrossed { _ = insert(.point(numbers: point.numbers, isCrossed: point.isCrossed), at: point.range) }
    }

    /// Changes the point on a line. It goes away once it says nothing.
    fileprivate mutating func changePoint(on line: NSRange, _ change: (inout [Int], inout Bool) -> Void) {
        var numbers: [Int] = [], isCrossed = false
        for (index, span) in spans.enumerated().reversed() {
            guard case .point(let own, let crossed) = span.kind, NSIntersectionRange(span.range, line).length > 0 else { continue }
            (numbers, isCrossed) = (own + numbers, isCrossed || crossed)
            spans.remove(at: index)
        }
        change(&numbers, &isCrossed)
        if !numbers.isEmpty || isCrossed { _ = insert(.point(numbers: numbers, isCrossed: isCrossed), at: line) }
    }

    func withoutPoints() -> Content { Content(text, spans: spans.filter { if case .point = $0.kind { false } else { true } }) }
}

extension Page {
    mutating func settlePoints() {
        body.settlePoints()
        for index in rounds.indices { rounds[index].settlePoints() }
        body.settleThoughts()
        overflow.settleThoughts()
        for index in rounds.indices { rounds[index].settleThoughts() }
        showing = min(showing, max(0, rounds.count - 1))
    }

    mutating func relink(_ isOld: (String) -> Bool, to target: String) {
        body.relink(isOld, to: target)
        overflow.relink(isOld, to: target)
        for index in rounds.indices { rounds[index].relink(isOld, to: target) }
    }

    private var nextNumber: Int { (([body] + rounds).flatMap(\.numbers).max() ?? 0) + 1 }

    /// Gives the points in a range numbers, so that a paragraph can be written from them.
    mutating func number(_ range: NSRange) -> [Int] {
        var found: [Int] = []
        for line in self[.points].lines(touching: range) {
            let next = nextNumber
            self[.points].changePoint(on: line) { numbers, _ in
                if numbers.isEmpty { numbers = [next] }
                found += numbers
            }
        }
        return found
    }

    /// Says that the paragraph at a place was written from these points.
    mutating func tie(_ numbers: [Int], at place: Int) {
        guard let line = body.lines(touching: NSRange(location: place, length: 0)).first else { return }
        body.changePoint(on: line) { own, _ in own += numbers.filter { !own.contains($0) } }
    }

    /// Whether every point in a range is crossed out.
    func isCrossed(_ range: NSRange) -> Bool {
        let used = body.numbers, points = self[.points]
        let lines = points.lines(touching: range)
        return !lines.isEmpty && lines.allSatisfy { line in
            points.spans.contains { span in
                guard case .point(let numbers, let isCrossed) = span.kind, NSIntersectionRange(span.range, line).length > 0 else { return false }
                return isCrossed || !used.isDisjoint(with: numbers)
            }
        }
    }

    /// Crosses points out by hand. When all are crossed out already, brings them back, also when it was a paragraph that crossed them out.
    mutating func crossOut(_ range: NSRange) {
        let isBack = isCrossed(range)
        var freed: Set<Int> = []
        for line in self[.points].lines(touching: range) {
            self[.points].changePoint(on: line) { numbers, isCrossed in
                isCrossed = !isBack
                if isBack { freed.formUnion(numbers) }
            }
        }
        guard !freed.isEmpty else { return }
        for line in body.ranges(of: freed) { body.changePoint(on: line) { numbers, _ in numbers.removeAll(where: freed.contains) } }
    }

    /// The draft becomes what the next one is written from. The note keeps its title and its tags. False when nothing was written yet.
    mutating func startNextDraft() -> Bool {
        let writing = body.writing
        guard writing.length > 0 else { return false }
        // What the old points gave rise to stays visible once the draft no longer holds their numbers.
        let used = body.numbers
        for index in rounds.indices {
            for line in rounds[index].ranges(of: used) { rounds[index].changePoint(on: line) { _, isCrossed in isCrossed = true } }
        }
        let range = body.writingRange
        body.replace(range, with: "")
        rounds.append(writing.withoutPoints())
        showing = rounds.count - 1
        return true
    }
}

extension Content {
    /// Where the writing is, between the title and the tags at the end.
    public var writingRange: NSRange {
        let start = Markdown.bodyStart(of: text), ns = text as NSString
        var end = ns.length
        // Lines of tags and metadata at the end belong to the note, not to its writing.
        while end > start {
            let line = ns.lineRange(for: NSRange(location: end - 1, length: 0))
            let words = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.location >= start, words.isEmpty || words == "---" || Self.isMetadata(words) else { break }
            end = line.location
        }
        while end > start, [10, 13, 32].contains(ns.character(at: end - 1)) { end -= 1 }
        return NSRange(location: start, length: max(0, end - start))
    }

    private static func isMetadata(_ line: String) -> Bool {
        line.range(of: #"^((tags:)?[ \t]*(#[\w/-]+[ \t]*)+|(uid|uuid|tags|publish|publish_secret):.*)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    var writing: Content { part(writingRange) }
}

extension NoteStore {
    /// Starts an essay from notes, which stay as they are: their writing is copied as its points. Returns the new note.
    public func startDraft(from files: [String]) throws -> Note? {
        let notes = files.compactMap(note)
        guard let first = notes.first else { return nil }
        var points = Content()
        for note in notes {
            let from = "From [[\(linkTarget(for: note))]]\n\n"
            points.replace(NSRange(location: points.length, length: 0), with: (points.length == 0 ? "" : "\n\n") + from)
            points.insert(note.page.body.writing.withoutPoints(), replacing: NSRange(location: points.length, length: 0))
        }
        let topics = Set(notes.map(\.topic)), topic = topics.count == 1 ? topics.first! : nil
        let draft = createDraft(title: first.title + ", draft", in: .essays)
        let file = try change(draft.file, as: nil) { page in
            page.rounds = [points]
            // Like any new note, with an empty line for the writing above its tags.
            let tags = Place.essays.set(in: "")
            page.body = Content("# \(first.title), draft\n\n" + (topic.map { Topic.set($0, in: tags) } ?? tags))
        }
        amend(file) { $0.draft = $0.text }
        otherChanges += 1
        try save()
        return note(file)
    }

    /// What the points in a range say, without their markers.
    public func points(at range: NSRange, in file: String) -> [String] {
        guard let points = note(file)?.page[.points] else { return [] }
        return points.lines(touching: range).map {
            (points.text as NSString).substring(with: $0).replacingOccurrences(of: #"^[ \t]*(?:(?:[-*+]|\d{1,9}[.)]) +)?"#, with: "", options: .regularExpression)
        }
    }

    /// Where a new paragraph goes: on the empty line at the caret, else below the caret's paragraph, which then needs an empty line made for it.
    public func newParagraph(near caret: Int, in file: String) -> (place: Int, needsRoom: Bool)? {
        guard let body = note(file)?.page.body else { return nil }
        let ns = body.text as NSString, area = body.writingRange
        guard area.length > 0 else { return (area.location, false) }
        func isBreak(_ index: Int) -> Bool { index < 0 || index >= ns.length || ns.character(at: index) == 10 }
        if caret >= area.location, caret <= ns.length, isBreak(caret), isBreak(caret - 1), isBreak(caret - 2), isBreak(caret + 1), caret <= NSMaxRange(area) + 2 { return (caret, false) }
        var place = min(max(caret, area.location), NSMaxRange(area))
        while place < NSMaxRange(area), !isBreak(place) { place += 1 }
        while place > area.location, isBreak(place - 1) { place -= 1 }
        return (place, true)
    }

    /// Whether a note is being written from points.
    public func hasPoints(_ file: String) -> Bool { note(file)?.page.rounds.isEmpty == false }

    /// Numbers points that a paragraph will be written from. This changes nothing he can see, so it is no step to undo.
    public func number(_ range: NSRange, in file: String) throws -> [Int] {
        var numbers: [Int] = []
        _ = try change(file, as: nil, keepsDate: true) { numbers = $0.number(range) }
        return numbers
    }

    /// Ties a paragraph to its points. It belongs to the typing that made the paragraph, so it is undone with it.
    public func tie(_ numbers: [Int], at place: Int, in file: String) throws -> String { try change(file, as: nil) { $0.tie(numbers, at: place) } }

    public func crossOut(_ range: NSRange, in file: String) throws -> String { try change(file) { $0.crossOut(range) } }

    /// Nil when nothing was written yet.
    public func startNextDraft(_ file: String) throws -> String? {
        var isDone = false
        let file = try change(file) { isDone = $0.startNextDraft() }
        return isDone ? file : nil
    }

    /// Shows an earlier version on the left.
    public func showRound(_ index: Int, of file: String) throws -> String {
        try change(file, as: nil, keepsDate: true) { if $0.rounds.indices.contains(index) { $0.showing = index } }
    }
}
