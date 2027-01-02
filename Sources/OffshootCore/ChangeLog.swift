import Foundation

/// The list of changes at the end of a note. It is ordinary text: a heading, and under each date what changed.
public enum ChangeLog {
    /// What differs between two states of a note, without its tags and its change log.
    public struct Changes: Equatable {
        /// Changes that can be named exactly: items added, moved or removed.
        public var lines: [String] = []
        /// Paragraphs that are only in the older text, and only in the newer one.
        public var before: [String] = [], after: [String] = []
        /// Whether passages were rewritten, which cannot be named exactly.
        public var needsWords: Bool { !before.isEmpty || !after.isEmpty }
        public var isEmpty: Bool { lines.isEmpty && before.isEmpty && after.isEmpty }
    }

    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text, options: [.caseInsensitive, .anchorsMatchLines]) }
    private static let heading = pattern(#"^(#{1,6})[ \t]+change ?log[ \t]*$"#)
    private static let anyHeading = pattern(#"^(#{1,6})[ \t]+.*$"#)
    private static let item = pattern(#"^(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ x]\][ \t]+)?"#)
    private static let link = pattern(#"!?\[([^\]\n]*)\]\([^)\n]*\)"#)

    private static func whole(_ text: String) -> NSRange { NSRange(location: 0, length: (text as NSString).length) }

    // MARK: Where it is

    /// Where the tags and other metadata at the end of a note start, with the line above them.
    static func end(of text: String) -> Int {
        let ns = text as NSString
        var end = ns.length, start = ns.length, seesMetadata = false
        while start > 0 {
            let range = ns.lineRange(for: NSRange(location: start - 1, length: 0)), line = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { if !seesMetadata { end = range.location } }
            else if line == "---" { end = range.location; seesMetadata = false }
            else if !Tag.lines(line).isEmpty { if !seesMetadata { end = range.location } }
            else if line.range(of: #"^[A-Za-z_]+:(\s|$)"#, options: .regularExpression) != nil { seesMetadata = true } // only under a `---`
            else { break }
            start = range.location
        }
        while end > 0, [9, 10, 13, 32].contains(ns.character(at: end - 1)) { end -= 1 }
        return end
    }

    /// The heading and everything under it, up to the next heading of its level or the tags.
    static func section(in text: String) -> (heading: NSRange, whole: NSRange)? {
        guard let found = heading.firstMatch(in: text, range: whole(text)) else { return nil }
        let start = NSMaxRange(found.range), last = max(start, end(of: text))
        let next = anyHeading.matches(in: text, range: NSRange(location: start, length: last - start)).first { $0.range(at: 1).length <= found.range(at: 1).length }
        return (found.range, NSRange(location: found.range.location, length: (next?.range.location ?? last) - found.range.location))
    }

    static func without(_ text: String) -> String { section(in: text).map { (text as NSString).replacingCharacters(in: $0.whole, with: "") } ?? text }

    /// The writer's own text: without metadata, tags and the change log.
    static func subject(of text: String) -> String {
        var text = text as NSString
        text = text.substring(to: end(of: text as String)) as NSString
        text = without(text as String) as NSString
        if let front = Markdown.frontMatter(of: text as String) { text = text.replacingCharacters(in: front, with: "") as NSString }
        return text as String
    }

    // MARK: Adding an entry

    /// The edit that adds lines under a date, newest date first. Lines added later on a day join that day's entry.
    public static func adding(_ lines: [String], on day: String, to text: String) -> (range: NSRange, text: String) {
        let ns = text as NSString, date = "- *\(day)*", words = lines.map { "\n    - " + $0 }.joined()
        guard let log = section(in: text) else {
            let end = end(of: text)
            return (NSRange(location: end, length: 0), "\n\n## Change log\n\n" + date + words)
        }
        let today = ns.range(of: "\n" + date, range: log.whole)
        if today.location != NSNotFound {
            var end = NSMaxRange(today)
            while end < NSMaxRange(log.whole) {
                let next = ns.lineRange(for: NSRange(location: end + 1, length: 0)), line = ns.substring(with: next)
                guard line.hasPrefix(" ") || line.hasPrefix("\t"), !line.allSatisfy(\.isWhitespace) else { break }
                end = NSMaxRange(next) - (line.hasSuffix("\n") ? 1 : 0)
                if end >= ns.length || NSMaxRange(next) == ns.length { break }
            }
            return (NSRange(location: end, length: 0), words)
        }
        let start = NSMaxRange(log.heading)
        var gap = start
        while gap < NSMaxRange(log.whole), [9, 10, 13, 32].contains(ns.character(at: gap)) { gap += 1 }
        let isLast = gap == NSMaxRange(log.whole), goesOn = gap < ns.length
        return (NSRange(location: start, length: gap - start), "\n\n" + date + words + (isLast ? (goesOn ? "\n\n" : "") : ns.substring(with: NSRange(location: gap, length: 1)) == "-" ? "\n" : "\n\n"))
    }

    // MARK: What changed

    private struct Block {
        var section: String, name: String?, text: String, isCrossedOut = false
        var key: String { ChangeLog.words(name ?? text).joined(separator: " ") }
    }

    static func words(_ text: String) -> [String] { plain(text).lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init) }

    /// Text without the addresses of its links and the marks of bold and italic.
    static func plain(_ text: String) -> String {
        Emphasis.removed(from: link.stringByReplacingMatches(in: text, range: whole(text), withTemplate: "$1"))
            .replacingOccurrences(of: #"\[\[([^\]\n]*)\]\]"#, with: "$1", options: .regularExpression).replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "~~", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Items of lists, and paragraphs. A paragraph that starts with a link is an item with the link's name.
    private static func blocks(_ text: String) -> [Block] {
        var found: [Block] = [], section = "", isOpen = false
        for line in text.components(separatedBy: "\n") {
            if line.allSatisfy(\.isWhitespace) { isOpen = false; continue }
            if let match = anyHeading.firstMatch(in: line, range: whole(line)) {
                if match.range(at: 1).length > 1 { section = plain((line as NSString).substring(from: match.range(at: 1).length)) }
                isOpen = false
                continue
            }
            let isInner = line.hasPrefix(" ") || line.hasPrefix("\t")
            if let marker = item.firstMatch(in: line, options: .anchored, range: whole(line)) {
                let words = (line as NSString).substring(from: marker.range.length)
                found.append(Block(section: section, name: name(of: words), text: words, isCrossedOut: words.hasPrefix("~~")))
            } else if let last = found.indices.last, isOpen || isInner && found[last].section == section {
                found[last].text += "\n" + line
            } else {
                found.append(Block(section: section, name: link.firstMatch(in: line, options: .anchored, range: whole(line)) == nil ? nil : name(of: line), text: line))
            }
            isOpen = true
        }
        return found
    }

    /// What an item is called. A long item is a thought and has no name.
    private static func name(of line: String) -> String? {
        if let match = link.firstMatch(in: line, options: .anchored, range: whole(line)), match.range(at: 1).length > 0, !line.hasPrefix("!") { return (line as NSString).substring(with: match.range(at: 1)) }
        let words = plain(line)
        return words.count <= 80 ? words : nil
    }

    /// How much two texts have in common, from 0 to 1.
    private static func likeness(_ a: String, _ b: String) -> Double {
        let (a, b) = (words(a), words(b))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return 2 * Double(a.count - b.difference(from: a).removals.count) / Double(a.count + b.count)
    }

    public static func changes(from old: String, to new: String) -> Changes {
        var changes = Changes()
        func title(_ text: String) -> String? { Markdown.headingText(of: text).map { plain((text as NSString).substring(with: $0)).replacingOccurrences(of: #"^\d{12}\s+"#, with: "", options: .regularExpression) } }
        if let was = title(old), let now = title(new), !was.isEmpty, words(was) != words(now) { changes.lines.append("Renamed from “\(was)”") }
        var gone = blocks(subject(of: old)), added = blocks(subject(of: new)), moved: [(Block, Block)] = []
        /// Takes out pairs that belong together, so that what is left was added or removed.
        func pair(_ isSame: (Block, Block) -> Bool, _ use: (Block, Block) -> Void = { _, _ in }) {
            var left: [Block] = []
            for block in gone {
                if let index = added.firstIndex(where: { isSame(block, $0) }) { use(block, added.remove(at: index)) } else { left.append(block) }
            }
            gone = left
        }
        func reworded(_ was: Block, _ now: Block) {
            if !was.isCrossedOut, now.isCrossedOut { return changes.lines.append("Crossed out: \(now.name ?? plain(now.text))") }
            guard words(was.text) != words(now.text) else { return }
            changes.before.append(was.text)
            changes.after.append(now.text)
        }
        pair { $0.section == $1.section && $0.key == $1.key && words($0.text) == words($1.text) && $0.isCrossedOut == $1.isCrossedOut }
        pair({ $0.name != nil && $1.name != nil && $0.section == $1.section && $0.key == $1.key }, reworded)
        pair({ $0.key == $1.key && ($0.name != nil) == ($1.name != nil) }) { was, now in
            moved.append((was, now))
            reworded(was, now)
        }
        pair({ ($0.name == nil || $1.name == nil || $0.section == $1.section) && likeness($0.text, $1.text) > 0.6 }, reworded)
        let isOneList = Set((gone + added + moved.flatMap { [$0.0, $0.1] }).map(\.section)).count < 2
        func list(_ verb: String, _ blocks: [Block], _ joint: String) {
            var sections: [(name: String, items: [String])] = []
            for block in blocks { if let name = block.name {
                if let index = sections.firstIndex(where: { $0.name == block.section }) { sections[index].items.append(name) } else { sections.append((block.section, [name])) }
            } }
            for (section, items) in sections { changes.lines.append("\(verb): \(items.joined(separator: ", "))" + (isOneList && verb != "Moved" || section.isEmpty ? "" : " (\(joint) \(section))")) }
        }
        list("Added", added, "to")
        list("Moved", moved.filter { $0.0.section != $0.1.section && $0.1.name != nil }.map(\.1), "to")
        list("Removed", gone, "from")
        changes.before += gone.filter { $0.name == nil }.map(\.text)
        changes.after += added.filter { $0.name == nil }.map(\.text)
        return changes
    }
}
