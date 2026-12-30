import Foundation

/// Moves lines of a note up and down: an item with everything nested under it, or a paragraph.
struct LineMoves {
    private struct Line { var range: NSRange; var words: String; var depth: Int? } // depth is nil for text that is no list item
    private let lines: [Line]
    /// The lines that may move: not the title above them, nor the tags below.
    private let open: Range<Int>
    private let ns: NSString

    init(_ content: Content, isNote: Bool) {
        let ns = content.text as NSString
        self.ns = ns
        var found: [Line] = [], start = 0
        while start <= ns.length {
            var next = 0, end = 0
            ns.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: start, length: 0))
            let words = ns.substring(with: NSRange(location: start, length: end - start))
            found.append(Line(range: NSRange(location: start, length: end - start), words: words, depth: Self.depth(words)))
            guard next > end else { break }
            start = next
        }
        lines = found
        let area = isNote ? content.writingRange : NSRange(location: 0, length: ns.length)
        let first = found.firstIndex { $0.range.location >= area.location } ?? found.count
        open = first..<max(first, (found.lastIndex { $0.range.location <= NSMaxRange(area) } ?? -1) + 1)
    }

    private static let item = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+]|\d{1,9}[.)]) +"#)
    private static func depth(_ line: String) -> Int? {
        item.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)).map { (line as NSString).substring(with: $0.range(at: 1)).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } }
    }
    private func isBlank(_ index: Int) -> Bool { lines[index].words.allSatisfy(\.isWhitespace) }
    private static func leading(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } }

    /// The last line of the unit that starts at a line: an item's nested lines go with it.
    private func end(of index: Int) -> Int {
        guard let depth = lines[index].depth else { return index }
        var last = index
        while last + 1 < open.upperBound, !isBlank(last + 1), Self.leading(lines[last + 1].words) > depth { last += 1 }
        return last
    }

    /// The lines that move for a selection, or nil when they cannot.
    func block(for selection: NSRange) -> ClosedRange<Int>? {
        var last = max(selection.location, NSMaxRange(selection) - (selection.length > 0 ? 1 : 0))
        last = min(last, ns.length)
        guard var first = lines.lastIndex(where: { $0.range.location <= selection.location }), var end = lines.lastIndex(where: { $0.range.location <= last }) else { return nil }
        while first < end, isBlank(first) { first += 1 }
        while end > first, isBlank(end) { end -= 1 }
        guard open.contains(first), open.contains(end), !isBlank(first) else { return nil }
        return first...max(end, self.end(of: end))
    }

    /// The line before which a block goes when it moves one place, and whether it needs an empty line of its own there.
    func target(moving block: ClosedRange<Int>, up: Bool) -> Int? {
        let depth = lines[block.lowerBound].depth
        if up {
            guard let above = (open.lowerBound..<block.lowerBound).last(where: { !isBlank($0) }) else { return nil }
            guard let other = lines[above].depth ?? (Self.leading(lines[above].words) > 0 ? .max : nil) else {
                // Past a heading or a paragraph: to the end of the list above it, if there is one.
                if depth != nil, let last = (open.lowerBound..<above).last(where: { !isBlank($0) }), lines[last].depth != nil { return last + 1 }
                return above
            }
            var top = above
            while top > open.lowerBound, (lines[top].depth ?? .max) > (depth ?? 0) { top -= 1 }
            if let depth, other >= 0, (lines[top].depth ?? 0) < depth { return nil } // it is the first item under its parent
            return top
        }
        guard let below = ((block.upperBound + 1)..<max(block.upperBound + 1, open.upperBound)).first(where: { !isBlank($0) }) else { return nil }
        guard let other = lines[below].depth else {
            // Past a heading or a paragraph: to the start of the list below it, if there is one.
            if depth != nil, let next = ((below + 1)..<max(below + 1, open.upperBound)).first(where: { !isBlank($0) }), lines[next].depth != nil { return next }
            return below + 1
        }
        if let depth, other < depth { return nil } // it is the last item under its parent
        return end(of: below) + 1
    }

    /// The places a dragged block can go to: before each line, with where that is in the text.
    func target(near place: Int, for block: ClosedRange<Int>) -> Int? {
        guard let index = lines.lastIndex(where: { $0.range.location <= place }) else { return nil }
        let target = min(max(index, open.lowerBound), open.upperBound)
        return target >= block.lowerBound && target <= block.upperBound + 1 ? nil : target
    }

    /// Where a line starts, or where the text ends for the line after the last.
    func start(of index: Int) -> Int { lines.indices.contains(index) ? lines[index].range.location : ns.length }
    func range(of block: ClosedRange<Int>) -> NSRange { NSUnionRange(lines[block.lowerBound].range, lines[block.upperBound].range) }
    var count: Int { lines.count }

    /// The content with a block moved before a line, and where the block then is. Nil when a passage crosses the edge of the block.
    func moved(_ block: ClosedRange<Int>, before target: Int, in content: Content) -> (content: Content, range: NSRange)? {
        guard target < block.lowerBound || target > block.upperBound + 1 else { return nil }
        let range = range(of: block)
        guard content.widened(range) == range else { return nil }
        // An item put among deeper ones takes their depth, so that it does not become their parent.
        let own = lines[block.lowerBound].depth, below = lines.indices.contains(target) ? lines[target].depth : nil
        let deeper = own.flatMap { own in below.map { max(0, $0 - own) } } ?? 0
        /// A paragraph or a heading keeps an empty line around it, and so does a list below one.
        func isApart(_ one: Int, _ other: Int) -> Bool { lines[one].depth == nil && lines[other].depth == nil }

        var parts = lines.indices.map { content.part(lines[$0].range) }
        let kept = block.map { index -> Content in
            var part = parts[index]
            if deeper > 0, !isBlank(index) { part.replace(NSRange(location: 0, length: 0), with: String(repeating: " ", count: deeper)) }
            return part
        }
        var order = Array(lines.indices)
        order.removeSubrange(block)
        // The gap the block leaves closes: two empty lines become one.
        let above = block.lowerBound - 1, after = block.upperBound + 1
        if order.contains(above), order.contains(after), isBlank(above), isBlank(after), target != after { order.removeAll { $0 == after } }
        let place = order.firstIndex { $0 >= target } ?? order.count
        let blank = -1
        var middle = Array(block)
        if place > 0, !isBlank(order[place - 1]), isApart(order[place - 1], block.lowerBound) { middle.insert(blank, at: 0) }
        if place < order.count, !isBlank(order[place]), lines[order[place]].depth == nil { middle.append(blank) }
        order.insert(contentsOf: middle, at: place)
        for (index, part) in zip(block, kept) { parts[index] = part }

        var result = Content(), new = NSRange(location: 0, length: 0)
        for (number, index) in order.enumerated() {
            if number > 0 { result.replace(NSRange(location: result.length, length: 0), with: "\n") }
            if index == block.lowerBound { new.location = result.length }
            if index != blank { result.insert(parts[index], replacing: NSRange(location: result.length, length: 0)) }
            if index == block.upperBound { new.length = result.length - new.location }
        }
        // Passages longer than a line are not in any line, so nothing may be lost.
        guard result.spans.count == content.spans.count else { return nil }
        return (result, new)
    }
}

extension NoteStore {
    /// Moves the lines of a selection one place up or down. Returns the note's file name and where the lines now are, or nil when they cannot move.
    public func moveLines(_ selection: NSRange, up: Bool, part: Part, in file: String) throws -> (file: String, range: NSRange)? {
        guard let content = note(file)?.page[part] else { return nil }
        let lines = LineMoves(content, isNote: part == .body)
        guard let block = lines.block(for: selection), let target = lines.target(moving: block, up: up) else { return nil }
        return try move(block, before: target, lines, part, file, content)
    }

    /// Moves the lines at one place before the line at another.
    public func moveLines(at selection: NSRange, near place: Int, part: Part, in file: String) throws -> (file: String, range: NSRange)? {
        guard let content = note(file)?.page[part] else { return nil }
        let lines = LineMoves(content, isNote: part == .body)
        guard let block = lines.block(for: selection), let target = place >= content.length ? lines.count : lines.target(near: place, for: block) else { return nil }
        return try move(block, before: target, lines, part, file, content)
    }

    /// The lines that go along when the line at a place is dragged.
    public func movingLines(at place: Int, part: Part, in file: String) -> NSRange? {
        guard let content = note(file)?.page[part] else { return nil }
        let lines = LineMoves(content, isNote: part == .body)
        return lines.block(for: NSRange(location: place, length: 0)).map(lines.range)
    }

    private func move(_ block: ClosedRange<Int>, before target: Int, _ lines: LineMoves, _ part: Part, _ file: String, _ content: Content) throws -> (file: String, range: NSRange)? {
        guard let done = lines.moved(block, before: target, in: content) else { return nil }
        let result = Lists.renumbered(done.content)
        // Numbers may get longer or shorter, so the block is found again by its first line.
        let line = (done.content.text as NSString).substring(to: done.range.location).filter { $0 == "\n" }.count
        let ends = (done.content.text as NSString).substring(with: done.range).filter { $0 == "\n" }.count
        let new = LineMoves(result, isNote: false)
        let file = try change(file) { $0[part] = result }
        return (file, new.range(of: line...(line + ends)))
    }
}

extension Lists {
    /// Makes the numbers of each numbered list follow on from its first. Lists numbered 1. 1. 1. stay that way.
    static func renumbered(_ content: Content) -> Content {
        var content = content
        let ns = content.text as NSString
        var edits: [(NSRange, String)] = [], start = 0
        let pattern = try! NSRegularExpression(pattern: #"^([ \t]*)(?:(\d{1,9})([.)])|[-*+]) +"#)
        var lines: [(depth: Int, number: Int?, range: NSRange)?] = []
        while start < ns.length {
            let line = ns.lineRange(for: NSRange(location: start, length: 0))
            if let match = pattern.firstMatch(in: content.text, range: line) {
                let depth = ns.substring(with: match.range(at: 1)).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                lines.append((depth, match.range(at: 2).location == NSNotFound ? nil : Int(ns.substring(with: match.range(at: 2))), match.range(at: 2)))
            } else { lines.append(nil) }
            start = NSMaxRange(line)
        }
        /// The items of one list, by the line they are on.
        func finish(_ items: [Int]) {
            let numbers = items.compactMap { lines[$0]!.number }
            guard numbers.count == items.count, let first = numbers.min(), Set(numbers).count > 1 else { return }
            for (offset, item) in items.enumerated() where lines[item]!.number != first + offset { edits.append((lines[item]!.range, String(first + offset))) }
        }
        var open: [Int: [Int]] = [:]
        for (index, line) in lines.enumerated() {
            guard let line else { open.values.forEach(finish); open = [:]; continue }
            for depth in open.keys where depth > line.depth { finish(open[depth]!); open[depth] = nil }
            open[line.depth, default: []].append(index)
        }
        open.values.forEach(finish)
        for (range, number) in edits.sorted(by: { $0.0.location > $1.0.location }) { content.replace(range, with: number) }
        return content
    }
}
