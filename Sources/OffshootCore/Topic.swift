import Foundation

/// What a note is about: its `#topic/…` tag. A note has one topic at most, and a note without one is unfinished.
public enum Topic {
    /// The topics Manan started with, in the order they are shown. Others come after them.
    public static let started: [(name: String, about: String)] = [
        ("self", "what is true of me"), ("living", "how to live, for anyone"), ("work", "getting things done, career"), ("notes", "note-taking and its tools"),
        ("writing", "writing and communicating"), ("people", "relationships, society"), ("culture", "books, music, games, art"), ("ai", "AI and working with it"),
        ("software", "programming, things to build"), ("world", "facts and places"),
    ]

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\w#&/\[(`])#topic/([\w-]+)(?![\w/-])"#, options: .caseInsensitive)

    private static func matches(_ text: String) -> [NSTextCheckingResult] { pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) }

    static func name(in text: String) -> String? { matches(text).first.map { (text as NSString).substring(with: $0.range(at: 1)).lowercased() } }

    /// A typed name as a tag can hold it.
    public static func clean(_ typed: String) -> String? {
        let name = typed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return name.contains { $0.isLetter || $0.isNumber } ? name : nil
    }

    /// The text with this topic instead of the one it had. A note that gets a topic is finished, so it leaves the inbox.
    static func set(_ name: String?, in text: String) -> String {
        guard let name else { return matches(text).reduce(text) { Tag.removed((text as NSString).substring(with: $1.range), from: $0) } }
        let text = withoutInbox(text)
        let tag = "#topic/" + name, found = matches(text)
        if !found.isEmpty {
            let new = NSMutableString(string: text)
            for match in found.dropFirst().reversed() {
                let hasSpace = match.range.location > 0 && new.character(at: match.range.location - 1) == 32
                new.deleteCharacters(in: hasSpace ? NSRange(location: match.range.location - 1, length: match.range.length + 1) : match.range)
            }
            new.replaceCharacters(in: found[0].range, with: tag)
            return new as String
        }
        return Tag.placed(tag, in: text)
    }

    /// Takes the inbox tag out of lines of tags. In a sentence it is the writer's text.
    private static func withoutInbox(_ text: String) -> String {
        let new = NSMutableString(string: text)
        for line in Tag.lines(text).reversed() {
            let words = new.substring(with: line.range)
            guard Tag.isOn(words, Tag.inbox) else { continue }
            var range = line.range
            let rest = Tag.removed(Tag.inbox, from: words)
            if rest.allSatisfy(\.isWhitespace) { while range.location > 0, new.character(at: range.location - 1) == 10 { range = NSRange(location: range.location - 1, length: range.length + 1) } }
            new.replaceCharacters(in: range, with: rest)
        }
        return new as String
    }

    /// The text when a topic is chosen for the tag being typed at `range` and the note has a topic elsewhere: that one changes, and what was typed goes. With it, where the caret belongs. Nil when it has none.
    public static func completed(_ name: String, at range: NSRange, in text: String) -> (text: String, caret: Int)? {
        let ns = text as NSString, hasSpace = range.location > 0 && ns.character(at: range.location - 1) == 32
        let start = hasSpace ? range.location - 1 : range.location
        let rest = ns.replacingCharacters(in: NSRange(location: start, length: NSMaxRange(range) - start), with: "")
        guard let old = matches(rest).first else { return nil }
        let new = set(name, in: rest), length = (new as NSString).length
        // A change above the caret moves it along.
        let caret = old.range.location < start ? length - ((rest as NSString).length - start) : start
        return (new, min(max(0, caret), length))
    }

    static func renamed(_ old: String, to name: String, in text: String) -> String {
        let new = NSMutableString(string: text)
        for match in matches(text).reversed() where new.substring(with: match.range(at: 1)).lowercased() == old { new.replaceCharacters(in: match.range(at: 1), with: name) }
        return new as String
    }
}

extension Topic {
    /// A row in the list a note's topic is chosen from. `name` is nil for no topic. A new row makes something, or is no ordinary choice.
    public struct Choice: Equatable {
        public let name: String?, title: String, detail: String, isNew: Bool
    }

    public static func notes(_ count: Int) -> String { count == 1 ? "1 note" : "\(count) notes" }

    /// What can be chosen for a note. A topic Manan started with can be chosen before any note has it.
    public static func choices(typed: String, current: String?, topics: [(name: String, count: Int)]) -> [Choice] {
        let typed = typed.trimmingCharacters(in: .whitespaces), name = clean(typed)
        let all = started.map { (name: $0.name, about: $0.about) } + topics.filter { topic in !started.contains { $0.name == topic.name } }.map { (name: $0.name, about: notes($0.count)) }
        var rows = all.filter { typed.isEmpty || $0.name.contains(name ?? typed) }.map { Choice(name: $0.name, title: $0.name, detail: $0.name == current ? "its topic now" : $0.about, isNew: false) }
        if let name, !all.contains(where: { $0.name == name }) { rows.append(Choice(name: name, title: "New topic “\(name)”", detail: "", isNew: true)) }
        if current != nil, typed.isEmpty { rows.append(Choice(name: nil, title: "No topic", detail: "unfinished", isNew: true)) }
        return rows
    }
}

extension NoteStore {
    /// The topics in use, with the number of notes in each.
    public var topics: [(name: String, count: Int)] {
        let counts = Dictionary(find("", order: .created).compactMap(\.topic).map { ($0, 1) }, uniquingKeysWith: +)
        let started = Topic.started.map(\.name)
        func place(_ name: String) -> Int { started.firstIndex(of: name) ?? started.count }
        return counts.map { (name: $0.key, count: $0.value) }.sorted { (place($0.name), $0.name) < (place($1.name), $1.name) }
    }

    public static let noTopic = "No topic yet"

    /// Every note once, or every note in a place, under its topic. Unfinished notes come first.
    public func byTopic(in place: Place? = nil, order: NoteOrder) -> [Related.Group] {
        let notes = Dictionary(grouping: place.map { listed(in: $0, order: order) } ?? find("", order: order)) { $0.topic ?? "" }
        return ([(name: "", title: Self.noTopic)] + topics.map { ($0.name, $0.name) }).compactMap { name, title in notes[name].map { Related.Group(title: title, notes: $0) } }
    }

    /// What the list shows for a place, or for all notes: its pinned notes in a group of their own, then the others, under their topics if asked for. Every note is there once.
    public func groups(in listing: Listing, byTopic: Bool, order: NoteOrder) -> [Related.Group] {
        let all = listing.place.map { listed(in: $0, order: order) } ?? listed("", order: order), pinned = all.filter(\.isPinned)
        let others = byTopic ? self.byTopic(in: listing.place, order: order).map { Related.Group(title: $0.title, notes: $0.notes.filter { !$0.isPinned }) } : [Related.Group(title: pinned.isEmpty ? nil : "Notes", notes: all.filter { !$0.isPinned })]
        return ([Related.Group(title: "Pinned", notes: pinned)] + others).filter { !$0.notes.isEmpty }
    }

    /// Gives a note this topic, or none. Like a move, this is no edit of the note, so its date stays. Returns the note's file name.
    public func setTopic(_ name: String?, on file: String) throws -> String {
        guard let text = note(file)?.text else { return file }
        return try update(file, text: Topic.set(name, in: text), keepsDate: true)
    }

    /// Renames a topic in every note. A name another topic has merges the two. This is no edit of the notes, so their dates stay. Returns how many notes changed.
    public func renameTopic(_ old: String, to name: String) throws -> Int {
        let files = find("", order: .created).filter { $0.topic == old }.map(\.file)
        for file in files { if let text = note(file)?.text { try update(file, text: Topic.renamed(old, to: name, in: text), keepsDate: true) } }
        return files.count
    }
}
