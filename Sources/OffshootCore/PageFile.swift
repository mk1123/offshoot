import Foundation

/// The text of an `.offshoot` file: Markdown, plus marks for what Markdown cannot say.
///
///     How do you {=*nurture|grow|ai:develop=} ideas?     versions; `*` is the one showing, `ai:` was written by an AI
///     {~I'm not sure this belongs.~}                     ghosted
///     {+Text an AI added.+}
///
///     {@3:- A point@}   {@3,4:A paragraph@}              point 3, and a paragraph written from points 3 and 4; `{@-:` is crossed out by hand
///
///     === overflow ===
///     A paragraph set aside.
///
///     === points ===                                     what the note is written from, then each earlier draft;
///     - A point                                          `=== points showing ===` when an earlier one is shown
///
///     {#k3x9ab:A thought#}                               a line, and the name its passages are kept under
///
///     === passages ===                                   what is behind the thoughts; a bare `#` holds passages nothing was written about
///     #k3x9ab
///     > Words from a page
///     [The page's name](https://…)
///     [[Another note#m4p7qd]]                            a thought in a note
///
/// The points come after the overflow, so that a version of the app that does not know them keeps them there.
/// A backslash before a mark makes it ordinary text. Backslashes anywhere else mean themselves.
public enum PageFile {
    public static let ending = "offshoot"
    private static let divider = Array("=== overflow ===".utf16)
    private static let points = Array("=== points ===".utf16), pointsShowing = Array("=== points showing ===".utf16)
    private static let passages = Array("=== passages ===".utf16)
    private static let longestDivider = pointsShowing.count

    private enum Mark: CaseIterable {
        case variants, ghost, aiText, point, thought
        var open: [UInt16] { Array((self == .variants ? "{=" : self == .ghost ? "{~" : self == .aiText ? "{+" : self == .point ? "{@" : "{#").utf16) }
        var close: [UInt16] { Array((self == .variants ? "=}" : self == .ghost ? "~}" : self == .aiText ? "+}" : self == .point ? "@}" : "#}").utf16) }
    }
    private static let bar = UInt16(124), star = UInt16(42), slash = UInt16(92), newline = UInt16(10)
    private static let ai = Array("ai:".utf16)

    /// What a backslash can be needed for at a place in the file.
    private struct Context {
        var around: Set<Mark> = []
        /// Marks that mean something only at the very start of a version.
        var atStart: [[UInt16]] = []
        /// Lines that would end this part of the file.
        var dividers: [[UInt16]]
        /// How many passages this one is inside. Past the limit, marks are read as text.
        var depth = 0
        static let deepest = 32

        func inside(_ mark: Mark, atStart: [[UInt16]] = []) -> Context { Context(around: around.union([mark]), atStart: atStart, dividers: dividers, depth: depth + 1) }
    }

    /// Whether a mark can begin with this character. `*` and `ai:` count only at the start of a version, which is checked apart.
    private static func canBeginMark(_ unit: UInt16) -> Bool {
        switch unit {
        case 123, 124, 61, 126, 43, 64, 35, slash: true // { | = ~ + @ # and the backslash
        default: false
        }
    }

    private static func has(_ token: [UInt16], _ text: [UInt16], at index: Int) -> Bool {
        index + token.count <= text.count && !token.indices.contains { text[index + $0] != token[$0] }
    }

    /// Whether the characters at `index` would be read as a mark. `runStart` is where the backslashes before them begin.
    private static func isMark(_ text: [UInt16], at index: Int, runStart: Int, contentStart: Int, startsLine: Bool, _ context: Context) -> Bool {
        guard index < text.count else { return false }
        if Mark.allCases.contains(where: { has($0.open, text, at: index) || context.around.contains($0) && has($0.close, text, at: index) }) { return true }
        if context.around.contains(.variants), text[index] == bar { return true }
        if runStart == contentStart, context.atStart.contains(where: { has($0, text, at: index) }) { return true }
        return startsLine && context.dividers.contains { isLine($0, text, at: index) }
    }

    private static func isLine(_ line: [UInt16], _ text: [UInt16], at index: Int) -> Bool {
        has(line, text, at: index) && (index + line.count == text.count || text[index + line.count] == newline)
    }

    // MARK: Writing

    public static func write(_ page: Page) -> String {
        var out = write(page.body, Context(dividers: [divider]), next: [])
        let behind = behind(page)
        if page.overflow != Content() || !page.rounds.isEmpty || !behind.isEmpty {
            out += [newline, newline] + divider + [newline] + write(page.overflow, Context(dividers: [points, pointsShowing, passages]), next: [])
        }
        for (index, round) in page.rounds.enumerated() {
            let isShowing = index == page.showing && index < page.rounds.count - 1
            out += [newline, newline] + (isShowing ? pointsShowing : points) + [newline] + write(round, Context(dividers: [points, pointsShowing, passages]), next: [])
        }
        if !behind.isEmpty { out += [newline, newline] + passages + [newline] + Array(behind.utf16) }
        return String(decoding: out, as: UTF16.self)
    }

    // MARK: Passages

    private static func behind(_ page: Page) -> String {
        func lines(_ support: Support) -> String {
            switch support {
            case .thought(let note, let id): return "[[\(note)#\(id)]]"
            case .quote(let quote):
                let words = quote.text.components(separatedBy: .newlines).map { $0.isEmpty ? ">" : "> " + $0 }
                let name = quote.title.components(separatedBy: CharacterSet(charactersIn: "[]\n")).joined()
                return (words + (quote.url.map { ["[\(name)](\($0.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")))"] } ?? [])).joined(separator: "\n")
            }
        }
        var found: [(String, [Support])] = []
        for thought in ([page.body, page.overflow] + page.rounds).flatMap(\.allThoughts) where !thought.behind.isEmpty && !found.contains(where: { $0.0 == thought.id }) { found.append((thought.id, thought.behind)) }
        if !page.loose.isEmpty { found.append(("", page.loose)) }
        return found.map { "#\($0.0)\n" + $0.1.map(lines).joined(separator: "\n\n") }.joined(separator: "\n\n")
    }

    private static let named = try! NSRegularExpression(pattern: #"^\[([^\]]*)\]\((https?://\S+|file://\S+)\)$"#)

    /// A line that is only `[name](address)`.
    static func link(_ line: String) -> (title: String, url: URL)? {
        let ns = line as NSString
        guard let match = named.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), let url = URL(string: ns.substring(with: match.range(at: 2))) else { return nil }
        return (ns.substring(with: match.range(at: 1)), url)
    }

    private static func readBehind(_ text: String) -> [String: [Support]] {
        var found: [String: [Support]] = [:], id = "", words: [String] = []
        func finish(_ title: String = "", _ url: URL? = nil) {
            if !words.isEmpty { found[id, default: []].append(.quote(Quote(words.joined(separator: "\n"), title: title, url: url))) }
            words = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix(">") { words.append(String(line.dropFirst(line.hasPrefix("> ") ? 2 : 1))) }
            else if line.hasPrefix("#") { finish(); id = String(line.dropFirst()) }
            else if line.hasPrefix("[["), line.hasSuffix("]]"), let sign = line.lastIndex(of: "#") {
                finish()
                found[id, default: []].append(.thought(note: String(line[line.index(line.startIndex, offsetBy: 2)..<sign]), id: String(line[line.index(after: sign)...].dropLast(2))))
            } else if let link = link(line) { finish(link.title, link.url) } else { finish() }
        }
        finish()
        return found
    }

    private static func write(_ content: Content, _ context: Context, next: [UInt16]) -> [UInt16] {
        // Built from the end, because whether a character needs a backslash depends on what is written after it.
        var pieces: [(range: NSRange, span: Int?)] = []
        var place = 0, index = 0
        while index < content.spans.count {
            let range = content.spans[index].range
            if range.location > place { pieces.append((NSRange(location: place, length: range.location - place), nil)) }
            pieces.append((range, index))
            place = NSMaxRange(range)
            index += 1
            while index < content.spans.count, Content.contains(range, content.spans[index].range) { index += 1 }
        }
        if place < content.length { pieces.append((NSRange(location: place, length: content.length - place), nil)) }

        let units = Array(content.text.utf16)
        var tail = next
        for (number, piece) in pieces.enumerated().reversed() {
            guard let span = piece.span else {
                tail = escape(units[piece.range.location..<NSMaxRange(piece.range)], startsContent: number == 0,
                              startsLine: number == 0 && context.depth == 0, context, next: tail)
                continue
            }
            tail = write(content, span, context) + tail
        }
        return Array(tail.dropLast(next.count))
    }

    private static func write(_ content: Content, _ index: Int, _ context: Context) -> [UInt16] {
        let inner = content.content(of: index)
        switch content.spans[index].kind {
        case .aiText:
            return Mark.aiText.open + write(inner, context.inside(.aiText), next: Mark.aiText.close) + Mark.aiText.close
        case .point(let numbers, let isCrossed):
            let start = Array((numbers.map(String.init).joined(separator: ",") + (isCrossed ? "-" : "") + ":").utf16)
            return Mark.point.open + start + write(inner, context.inside(.point), next: Mark.point.close) + Mark.point.close
        case .thought(let thought):
            return Mark.thought.open + Array((thought.id + ":").utf16) + write(inner, context.inside(.thought), next: Mark.thought.close) + Mark.thought.close
        case .ghost(let author):
            let context = context.inside(.ghost, atStart: author == .ai ? [] : [ai])
            return Mark.ghost.open + (author == .ai ? ai : []) + write(inner, context, next: Mark.ghost.close) + Mark.ghost.close
        case .variants(let variants):
            var out = Mark.variants.open
            let versions = content.versions(of: index)
            for (number, version) in versions.enumerated() {
                let isShowing = number == variants.showing
                let end = number == versions.count - 1 ? Mark.variants.close : [bar]
                let starts = version.author == .ai ? [] : isShowing ? [ai] : [[star], ai]
                out += (isShowing ? [star] : []) + (version.author == .ai ? ai : [])
                out += write(version.content, context.inside(.variants, atStart: starts), next: end) + end
            }
            return out
        }
    }

    /// Adds backslashes where text would be read as a mark. Returns the text followed by `next`.
    private static func escape(_ text: ArraySlice<UInt16>, startsContent: Bool, startsLine: Bool, _ context: Context, next: [UInt16]) -> [UInt16] {
        var reversed = Array(next.reversed())
        let longest = longestDivider + 1
        for index in text.indices.reversed() {
            let unit = text[index]
            if index > text.startIndex, text[index - 1] != slash, !canBeginMark(unit) { reversed.append(unit); continue }
            // The start of a line or a version is before any backslashes there.
            var first = index
            while first > text.startIndex, text[first - 1] == slash { first -= 1 }
            let begins = first == text.startIndex
            let lineStart = begins ? startsLine : text[first - 1] == newline
            func ahead(from skip: Int) -> [UInt16] { Array(reversed.dropLast(skip).suffix(longest).reversed()) }
            func marks(_ window: [UInt16]) -> Bool {
                isMark(window, at: 0, runStart: 0, contentStart: begins && startsContent ? 0 : -1, startsLine: lineStart, context)
            }
            if unit == slash {
                var run = 0
                while run < reversed.count, reversed[reversed.count - 1 - run] == slash { run += 1 }
                reversed.append(slash)
                if marks(ahead(from: run + 1)) { reversed.append(slash) }
            } else {
                reversed.append(unit)
                if marks(ahead(from: 0)) { reversed.append(slash) }
            }
        }
        return reversed.reversed()
    }

    // MARK: Reading

    public static func read(_ file: String) -> Page {
        guard let (body, rest, _) = split(Array(file.utf16), at: [divider]) else { return Page(body: read(Array(file.utf16), Context(dividers: [divider]))) }
        let context = Context(dividers: [points, pointsShowing, passages])
        var parts: [Content] = [], showing: Int?, text = rest, behind: [String: [Support]]?
        while behind == nil, let (part, rest, line) = split(text, at: [points, pointsShowing, passages]) {
            parts.append(read(part, context))
            if line == passages { behind = readBehind(String(decoding: rest, as: UTF16.self)) }
            if line == pointsShowing { showing = parts.count - 1 }
            text = rest
        }
        if behind == nil { parts.append(read(text, context)) }
        var page = Page(body: read(body, Context(dividers: [divider])), overflow: parts[0], rounds: Array(parts.dropFirst()), showing: showing)
        if let behind {
            page.body.changeThoughts { $0.behind = behind[$0.id] ?? [] }
            page.overflow.changeThoughts { $0.behind = behind[$0.id] ?? [] }
            for index in page.rounds.indices { page.rounds[index].changeThoughts { $0.behind = behind[$0.id] ?? [] } }
            page.loose = behind[""] ?? []
        }
        return page
    }

    /// The text before and after the first line that is one of these.
    private static func split(_ text: [UInt16], at lines: [[UInt16]]) -> (before: [UInt16], after: [UInt16], line: [UInt16])? {
        var start = 0
        while true {
            if let line = lines.first(where: { isLine($0, text, at: start) }) {
                return (Array(text[..<max(0, start - (start >= 2 && text[start - 2] == newline ? 2 : min(1, start)))]), Array(text.dropFirst(start + line.count + 1)), line)
            }
            guard let end = text[start...].firstIndex(of: newline) else { return nil }
            start = end + 1
        }
    }

    private static func read(_ text: [UInt16], _ context: Context) -> Content {
        var reader = Reader(text: text)
        let (units, spans) = reader.content(context, isOuter: true)
        return Content(String(decoding: units, as: UTF16.self), spans: spans)
    }

    private struct Reader {
        let text: [UInt16]
        var index = 0
        /// Opening marks already found to have no matching end, so that badly nested marks are read only once.
        var unmatched: Set<Int> = []

        /// Reads up to the bar or closing mark that ends this content. Marks that do not fit together are read as text.
        mutating func content(_ context: Context, isOuter: Bool = false) -> ([UInt16], [Span]) {
            var out: [UInt16] = [], spans: [Span] = []
            let start = index
            while index < text.count {
                if index > start, !canBeginMark(text[index]) { out.append(text[index]); index += 1; continue }
                let runStart = index
                while index < text.count, text[index] == slash { index += 1 }
                let run = index - runStart
                let startsLine = runStart == 0 || text[runStart - 1] == newline
                guard isMark(text, at: index, runStart: runStart, contentStart: start, startsLine: startsLine, context) else {
                    out += Array(repeating: slash, count: run)
                    if index < text.count { out.append(text[index]); index += 1 }
                    continue
                }
                out += Array(repeating: slash, count: run / 2)
                if run % 2 == 1 { out.append(text[index]); index += 1; continue }
                if let mark = Mark.allCases.first(where: { has($0.open, text, at: index) }) {
                    let before = index
                    if context.depth < Context.deepest, !unmatched.contains(before), let (units, found) = passage(mark, context) {
                        spans += found.map { $0.shifted(out.count) }
                        out += units
                    } else {
                        unmatched.insert(before)
                        index = before + 1
                        out.append(text[before])
                    }
                    continue
                }
                if isOuter { out.append(text[index]); index += 1; continue }
                return (out, spans)
            }
            return (out, spans)
        }

        private mutating func skip(_ token: [UInt16]) -> Bool {
            guard has(token, text, at: index) else { return false }
            index += token.count
            return true
        }

        /// Reads `3,4:`, or with `-` before the colon when crossed out by hand.
        private mutating func pointStart() -> (numbers: [Int], isCrossed: Bool)? {
            guard let colon = text[index...].prefix(200).firstIndex(of: 58) else { return nil }
            var start = String(decoding: text[index..<colon], as: UTF16.self)
            let isCrossed = start.hasSuffix("-")
            if isCrossed { start.removeLast() }
            let numbers = start.split(separator: ",", omittingEmptySubsequences: false).map { $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
            guard start.isEmpty ? isCrossed : !numbers.contains(nil) else { return nil }
            index = colon + 1
            return (start.isEmpty ? [] : numbers.compactMap { $0 }, isCrossed)
        }

        private mutating func passage(_ mark: Mark, _ context: Context) -> ([UInt16], [Span])? {
            index += 2
            if mark == .point {
                guard let (numbers, isCrossed) = pointStart() else { return nil }
                let (units, inner) = content(context.inside(.point))
                guard skip(mark.close), !units.isEmpty else { return nil }
                return (units, [Span(range: NSRange(location: 0, length: units.count), kind: .point(numbers: numbers, isCrossed: isCrossed))] + inner)
            }
            if mark == .thought {
                guard let colon = text[index...].prefix(20).firstIndex(of: 58), colon > index, text[index..<colon].allSatisfy({ (97...122).contains($0) || (48...57).contains($0) }) else { return nil }
                let id = String(decoding: text[index..<colon], as: UTF16.self)
                index = colon + 1
                let (units, inner) = content(context.inside(.thought))
                guard skip(mark.close), !units.isEmpty else { return nil }
                return (units, [Span(range: NSRange(location: 0, length: units.count), kind: .thought(Thought(id: id, behind: [])))] + inner)
            }
            if mark != .variants {
                let isAI = mark == .ghost && skip(ai)
                let (units, inner) = content(context.inside(mark, atStart: mark == .ghost && !isAI ? [ai] : []))
                guard skip(mark.close) else { return nil }
                return (units, [Span(range: NSRange(location: 0, length: units.count), kind: mark == .aiText ? .aiText : .ghost(isAI ? .ai : .me))] + inner)
            }
            var versions: [Version] = [], showing: Int?
            while true {
                let isShowing = skip([star])
                if isShowing { if showing != nil { return nil }; showing = versions.count }
                let isAI = skip(ai)
                let (units, inner) = content(context.inside(.variants, atStart: isAI ? [] : isShowing ? [ai] : [[star], ai]))
                versions.append(Version(content: Content(String(decoding: units, as: UTF16.self), spans: inner), author: isAI ? .ai : .me))
                if skip(mark.close) { break }
                guard skip([bar]) else { return nil }
            }
            guard let showing, versions.count > 1 else { return nil }
            let version = versions[showing]
            let kind = Span.Kind.variants(Variants(before: Array(versions[..<showing]), author: version.author, after: Array(versions[(showing + 1)...])))
            return (Array(version.content.text.utf16), [Span(range: NSRange(location: 0, length: version.content.length), kind: kind)] + version.content.spans)
        }
    }
}
