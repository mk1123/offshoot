import Foundation

// A thought is one line in a note. What is behind it, passages from a source or thoughts from any note, is kept with the line and is not part of its text.

/// Words from a page or a PDF.
public struct Quote: Equatable {
    public var text: String
    /// The page's name, and its address.
    public var title: String, url: URL?
    public init(_ text: String, title: String = "", url: URL? = nil) { (self.text, self.title, self.url) = (text, title, url) }
}

public enum Support: Equatable {
    case quote(Quote)
    /// A thought in a note, named as a link names it. The words stay there.
    case thought(note: String, id: String)

    /// For searching, and for finding links.
    public var words: String { switch self { case .quote(let quote): quote.text; case .thought(let note, _): "[[\(note)]]" } }
}

public struct Thought: Equatable {
    /// Names the line for the thoughts it is behind.
    public internal(set) var id: String
    public internal(set) var behind: [Support]

    static func newID(besides used: Set<String>) -> String {
        while true {
            let id = String((0..<6).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! })
            if !used.contains(id) { return id }
        }
    }

    mutating func add(_ more: [Support]) { for support in more where !behind.contains(support) { behind.append(support) } }
}

extension Span {
    public var thought: Thought? { if case .thought(let thought) = kind { thought } else { nil } }
}

extension Content {
    /// The thought on the line at a place.
    public func thought(at place: Int) -> Thought? {
        guard let line = lines(touching: NSRange(location: min(place, length), length: 0)).first else { return nil }
        return spans.first { $0.thought != nil && NSIntersectionRange($0.range, line).length > 0 }?.thought
    }

    public func line(of id: String) -> NSRange? { spans.first { $0.thought?.id == id }?.range }

    /// Keeps each thought on one whole line after an edit. A line that was split keeps it on the first part, and joined lines share what was behind both.
    mutating func settleThoughts() {
        guard spans.contains(where: { $0.thought != nil }) else { return }
        var found: [(line: NSRange, thought: Thought)] = [], used: Set<String> = []
        for span in spans {
            guard var thought = span.thought, let line = lines(touching: span.range).first else { continue }
            if let index = found.firstIndex(where: { $0.line == line }) { found[index].thought.add(thought.behind); continue }
            if used.contains(thought.id) { thought.id = Thought.newID(besides: used) } // a copy is a thought of its own
            used.insert(thought.id)
            found.append((line, thought))
        }
        spans.removeAll { $0.thought != nil }
        for (line, thought) in found { _ = insert(.thought(thought), at: line) }
    }

    /// Makes a line a thought if it is none yet, and puts more behind it.
    mutating func think(on line: NSRange, id: String? = nil, behind: [Support] = []) -> String {
        if let index = spans.firstIndex(where: { $0.thought != nil && NSIntersectionRange($0.range, line).length > 0 }), var thought = spans[index].thought {
            thought.add(behind)
            spans[index].kind = .thought(thought)
            return thought.id
        }
        let id = id ?? Thought.newID(besides: Set(spans.compactMap(\.thought?.id)))
        _ = insert(.thought(Thought(id: id, behind: behind)), at: line)
        return id
    }

    /// Every thought here, also in versions that are not showing.
    var allThoughts: [Thought] {
        spans.flatMap { span -> [Thought] in
            if let thought = span.thought { return [thought] }
            return span.variants.map { ($0.before + $0.after).flatMap(\.content.allThoughts) } ?? []
        }
    }

    mutating func changeThoughts(_ change: (inout Thought) -> Void) {
        for index in spans.indices {
            switch spans[index].kind {
            case .thought(var thought):
                change(&thought)
                spans[index].kind = .thought(thought)
            case .variants(var variants):
                for i in variants.before.indices { variants.before[i].content.changeThoughts(change) }
                for i in variants.after.indices { variants.after[i].content.changeThoughts(change) }
                spans[index].kind = .variants(variants)
            default: break
            }
        }
    }

    private static let notWriting = try! NSRegularExpression(pattern: #"^\s*(?:>.*|#{1,6} .*|(?:[-*+] +)?https?://\S+|!\[[^\]]*\]\([^)]*\)|(?:[\w ]{1,20}: *)?(?:\[\[[^\]]+\]\][ ,.:]*)+|-{3,}|(?:#[\w/-]+\s*)+|(?:uid|uuid|tags|publish|publish_secret):.*)\s*$"#, options: .caseInsensitive)

    /// The lines that say something: no title, address, picture, quote, tag, or line with only links.
    var ownLines: [NSRange] {
        let ns = text as NSString, start = Markdown.frontMatter(of: text).map(NSMaxRange) ?? 0
        return lines(touching: NSRange(location: 0, length: ns.length)).filter {
            $0.location >= start && Self.notWriting.firstMatch(in: ns.substring(with: $0), range: NSRange(location: 0, length: $0.length)) == nil
        }
    }

    /// The lines directly under a thought, which are behind it and in this note.
    func children(of id: String, named names: Set<String>) -> [String] {
        spans.first { $0.thought?.id == id }?.thought?.behind.compactMap {
            if case .thought(let note, let child) = $0, names.contains(note), child != id, line(of: child) != nil { child } else { nil }
        } ?? []
    }

    /// How many of this note's thoughts each line is under.
    public func depths(named names: Set<String>) -> [String: Int] {
        var depths: [String: Int] = [:]
        func visit(_ id: String, _ depth: Int, _ path: Set<String>) {
            guard !path.contains(id), depths[id, default: -1] < depth else { return }
            depths[id] = depth
            for child in children(of: id, named: names) { visit(child, depth + 1, path.union([id])) }
        }
        for id in spans.compactMap(\.thought?.id) { visit(id, 0, []) }
        return depths.filter { $0.value > 0 }
    }
}

extension Page {
    /// Which of his lines a quote in the text belongs with.
    public enum Side { case before, after, none }

    /// Takes the quotes out of the text and puts each behind the line it belongs with. One that belongs with none is kept in `loose`.
    /// `side` is asked for each quote, with the lines of writing around it.
    mutating func tuckQuotes(_ side: (_ quote: String, _ before: String?, _ after: String?) -> Side) {
        let ns = body.text as NSString, address = WebPage.address(ofNote: body.text), own = body.ownLines
        var blocks: [(range: NSRange, quote: Quote)] = [], run: [String] = [], start = 0
        func finish(_ end: Int, title: String = "", url: URL? = nil) {
            while run.first?.isEmpty == true { run.removeFirst() }
            while run.last?.isEmpty == true { run.removeLast() }
            if !run.isEmpty { blocks.append((NSRange(location: start, length: end - start), Quote(run.joined(separator: "\n"), title: title, url: url ?? address))) }
            run = []
        }
        var last = 0
        for line in body.lines(touching: NSRange(location: 0, length: ns.length)) {
            let words = ns.substring(with: line)
            guard words.hasPrefix(">") else { finish(last); continue }
            if ns.substring(with: NSRange(location: last, length: line.location - last)).filter({ $0 == "\n" }).count > 1 { finish(last) }
            if run.isEmpty { start = line.location }
            last = NSMaxRange(line)
            let said = words.dropFirst().trimmingCharacters(in: .whitespaces)
            if let link = PageFile.link(said) { finish(last, title: link.title, url: link.url) } else { run.append(said) }
        }
        finish(last)
        for (range, quote) in blocks.reversed() {
            let before = own.last { NSMaxRange($0) <= range.location }, after = own.first { $0.location >= NSMaxRange(range) }
            let line: NSRange? = switch side(quote.text, before.map(ns.substring), after.map(ns.substring)) { case .before: before; case .after: after; case .none: nil }
            if let line {
                // Quotes are taken from the end, so the first one goes in front.
                let old = body.thought(at: line.location)?.behind ?? []
                let id = body.think(on: line)
                body.changeThoughts { if $0.id == id { $0.behind = [.quote(quote)] + old } }
            } else { loose.insert(.quote(quote), at: 0) }
        }
        for (range, _) in blocks.reversed() {
            var gap = range
            while NSMaxRange(gap) < (body.text as NSString).length, (body.text as NSString).character(at: NSMaxRange(gap)) == 10 { gap.length += 1 }
            body.replace(gap, with: "")
        }
    }

    /// The usual side: the line below a quote says what he thought of it, unless the one above leads into it.
    public static func usualSide(_ quote: String, _ before: String?, _ after: String?) -> Side {
        if before?.hasSuffix(":") == true { return .before }
        return after != nil ? .after : before != nil ? .before : .none
    }
}

/// A line he wrote, as the view of linked notes lists it.
public struct OwnThought: Equatable {
    public let file: String, range: NSRange, text: String
    public let thought: Thought?
}

extension NoteStore {
    // MARK: Linked notes

    /// The notes directly connected to a note: those it links to, then those that link to it.
    public func linked(with file: String) -> [Note] {
        guard let note = note(file) else { return [] }
        var found: [Note] = []
        for other in Links.all(in: note.page.body.everything).compactMap({ resolve($0.target) }) + backlinks(to: file).sorted(by: { $0.created < $1.created })
        where other.file != note.file && !found.contains(where: { $0.file == other.file }) { found.append(other) }
        // The address of a page links to the note about that page.
        let own = WebPage.address(ofNote: note.text).map(WebPage.key), mentioned = WebPage.addresses(in: note.text).filter { $0 != own }
        if !mentioned.isEmpty || own != nil {
            for other in find("", order: .created).reversed() where other.file != note.file && !found.contains(where: { $0.file == other.file }) {
                let about = WebPage.address(ofNote: other.text).map(WebPage.key)
                if about.map(mentioned.contains) == true || own.map({ $0 != about && Search.contains(other.searchable, Note.fold($0)) && WebPage.addresses(in: other.text).contains($0) }) == true { found.append(other) }
            }
        }
        return found
    }

    /// The notes that those link to, which are not connected to this one themselves.
    public func further(from file: String) -> [Note] {
        let near = linked(with: file)
        var found: [Note] = []
        for other in near.flatMap({ Links.all(in: $0.page.body.everything) }).compactMap({ resolve($0.target) })
        where other.file != file && !(near + found).contains(where: { $0.file == other.file }) { found.append(other) }
        return found
    }

    /// What he wrote in a note, line by line.
    public func thoughts(in file: String) -> [OwnThought] {
        guard let body = note(file)?.page.body else { return [] }
        return body.ownLines.map { OwnThought(file: file, range: $0, text: (body.text as NSString).substring(with: $0), thought: body.thought(at: $0.location)) }
    }

    /// The line a thought behind another one is on, wherever its note is now.
    public func line(of support: Support) -> OwnThought? {
        guard case .thought(let name, let id) = support, let note = resolve(name), let range = note.page.body.line(of: id) else { return nil }
        return OwnThought(file: note.file, range: range, text: (note.text as NSString).substring(with: range), thought: note.page.body.thought(at: range.location))
    }

    /// The names this note's own thoughts are known by.
    public func names(of file: String) -> Set<String> { note(file).map { [linkTarget(for: $0), $0.title, $0.stem] } ?? [] }

    // MARK: Writing thoughts

    /// Names a line so that it can be behind another thought. Nothing he can see changes, so the date stays and there is nothing to undo.
    public func support(at place: Int, in file: String) throws -> Support? {
        guard let note = note(file), let line = note.page.body.lines(touching: NSRange(location: place, length: 0)).first else { return nil }
        let words = (note.text as NSString).substring(with: line)
        var id = note.page.body.thought(at: line.location)?.id
        if id == nil {
            let file = try change(file, as: nil, keepsDate: true) { id = $0.body.think(on: line) }
            // Undoing earlier writing keeps the name.
            amend(file) { note in note.history.update { page in
                if let same = page.body.ownLines.first(where: { (page.body.text as NSString).substring(with: $0) == words }) { _ = page.body.think(on: same, id: id) }
            } }
        }
        guard let id, let now = self.note(file) ?? resolve(note.title) else { return nil }
        return .thought(note: linkTarget(for: now), id: id)
    }

    /// Writes a new thought. It goes above those of this note that it is about, else below the paragraph at the caret, else at the end.
    /// Returns the note's file name and where the thought is.
    public func write(_ text: String, behind: [Support], near caret: Int? = nil, in file: String, session: Int? = nil) throws -> (file: String, range: NSRange) {
        var range = NSRange(location: 0, length: 0)
        guard let note = note(file) else { return (file, range) }
        let names = names(of: file), body = note.page.body
        let under = behind.compactMap { support -> String? in
            if case .thought(let name, let id) = support, names.contains(name), body.line(of: id) != nil { id } else { nil }
        }
        let spot = caret.flatMap { newParagraph(near: $0, in: file) } ?? lineAtEnd(of: file)
        let file = try change(file, as: session.map(History.Edit.session) ?? .command) { page in
            var new = Content(text)
            _ = new.think(on: NSRange(location: 0, length: new.length), id: Thought.newID(besides: Set(page.body.allThoughts.map(\.id))), behind: behind)
            if !under.isEmpty { range = page.body.group(under, below: new, named: names); return }
            if spot.needsRoom { page.body.replace(NSRange(location: spot.place, length: 0), with: "\n\n") }
            let place = spot.place + (spot.needsRoom ? 2 : 0)
            page.body.insert(new, replacing: NSRange(location: place, length: 0))
            range = NSRange(location: place, length: new.length)
            let ns = page.body.text as NSString
            if NSMaxRange(range) < ns.length, ns.character(at: NSMaxRange(range)) != 10 { page.body.replace(NSRange(location: NSMaxRange(range), length: 0), with: "\n\n") }
        }
        return (file, range)
    }

    /// Puts more behind a line that is there already.
    public func add(_ behind: [Support], toLineAt place: Int, in file: String, session: Int? = nil) throws -> String {
        try change(file, as: session.map(History.Edit.session) ?? .command) { page in
            guard let line = page.body.lines(touching: NSRange(location: place, length: 0)).first else { return }
            let own = page.body.thought(at: line.location)?.id
            _ = page.body.think(on: line, behind: behind.filter { if case .thought(_, let id) = $0 { id != own } else { true } })
        }
    }

    /// The passages in a note that nothing was written about.
    public func loose(in file: String) -> [Quote] { note(file)?.page.loose.compactMap { if case .quote(let quote) = $0 { quote } else { nil } } ?? [] }

    /// Adds a link below the writing: with the links that end it, or as a paragraph of its own.
    public func addLink(_ link: String, to file: String) throws -> String {
        try change(file) { page in
            let area = page.body.writingRange, last = page.body.lines(touching: NSRange(location: max(area.location, NSMaxRange(area) - 1), length: 0)).last
            let isAfterLink = last.map { Links.all(in: page.body.text, range: $0).first?.range == $0 } ?? false
            page.body.replace(NSRange(location: NSMaxRange(area), length: 0), with: (area.length == 0 ? "" : isAfterLink ? "\n" : "\n\n") + link)
        }
    }

    /// Keeps a passage with the note until something is written about it.
    public func keep(_ quote: Quote, in file: String) throws -> String { try change(file) { if !$0.loose.contains(.quote(quote)) { $0.loose.append(.quote(quote)) } } }

    /// A passage that was waiting got a thought.
    public func dropLoose(_ quote: Quote, in file: String, session: Int? = nil) throws -> String {
        try change(file, as: session.map(History.Edit.session) ?? .command) { $0.loose.removeAll { $0 == .quote(quote) } }
    }

    private static func isOnlyLinks(_ line: String) -> Bool { line.range(of: #"^\s*(?:\[\[[^\]]+\]\]\s*)+$"#, options: .regularExpression) != nil }

    /// The empty line at the end of the writing, or where one has to be made.
    public func lineAtEnd(of file: String) -> (place: Int, needsRoom: Bool) {
        guard let body = note(file)?.page.body else { return (0, false) }
        let ns = body.text as NSString
        var area = body.writingRange
        // Links that end a note stay below what is written.
        while area.length > 0, let last = body.lines(touching: NSRange(location: NSMaxRange(area) - 1, length: 0)).last, last.location >= area.location, Self.isOnlyLinks(ns.substring(with: last)) {
            area.length = last.location - area.location
            while area.length > 0, [10, 13, 32].contains(ns.character(at: NSMaxRange(area) - 1)) { area.length -= 1 }
        }
        let end = NSMaxRange(area)
        guard area.length > 0 else { return (area.location, false) }
        var breaks = 0
        while end + breaks < ns.length, ns.character(at: end + breaks) == 10 { breaks += 1 }
        return breaks >= 4 || breaks >= 2 && end + breaks == ns.length ? (end + 2, false) : (end, true)
    }

    /// Takes one thing away from behind a line.
    public func remove(_ support: Support, from id: String, in file: String) throws -> String {
        try change(file) { page in page.body.changeThoughts { if $0.id == id { $0.behind.removeAll { $0 == support } } } }
    }

    /// Puts the quotes in a note's text behind its lines.
    public func tuckQuotes(in file: String, keepsDate: Bool = false, _ side: (String, String?, String?) -> Page.Side = Page.usualSide) throws -> String {
        try change(file, keepsDate: keepsDate) { $0.tuckQuotes(side) }
    }
}

extension Note {
    /// Every passage here from a page, whether something was written about it or not.
    public func quotes(from pages: [URL]) -> [String] {
        let keys = Set(pages.map(WebPage.key))
        let kept = (([page.body, page.overflow] + page.rounds).flatMap(\.allThoughts).flatMap(\.behind) + page.loose).compactMap { support -> String? in
            if case .quote(let quote) = support, let url = quote.url, keys.contains(WebPage.key(url)) { quote.text } else { nil }
        }
        // A passage can be in the text too, or behind several thoughts.
        var seen: Set<String> = []
        return ((pages.first.map { WebPage.quotes(in: text, from: $0) } ?? []) + kept).filter { seen.insert($0).inserted }
    }
    public var hasFaded: Bool { page.body.spans.contains(where: \.isGhost) }
}

extension Content {
    /// Puts lines, each with those under it, below a new one that stands where the first of them was. Returns where the new one is.
    fileprivate mutating func group(_ ids: [String], below new: Content, named names: Set<String>) -> NSRange {
        var order: [String] = []
        func take(_ id: String) {
            guard !order.contains(id) else { return }
            order.append(id)
            children(of: id, named: names).forEach(take)
        }
        ids.sorted { line(of: $0)!.location < line(of: $1)!.location }.forEach(take)
        let lines = order.compactMap(line(of:)), place = lines.map(\.location).min() ?? length
        var block = new
        for line in lines {
            block.replace(NSRange(location: block.length, length: 0), with: "\n\n")
            block.insert(part(line), replacing: NSRange(location: block.length, length: 0))
        }
        for var line in lines.sorted(by: { $0.location > $1.location }) {
            while NSMaxRange(line) < length, (text as NSString).character(at: NSMaxRange(line)) == 10 { line.length += 1 }
            spans.removeAll { Self.contains(line, $0.range) }
            replace(line, with: "")
        }
        let isLast = place >= length
        insert(block, replacing: NSRange(location: place, length: 0))
        if !isLast { replace(NSRange(location: place + block.length, length: 0), with: "\n\n") }
        return NSRange(location: place, length: new.length)
    }
}
