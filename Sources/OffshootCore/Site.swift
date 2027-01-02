import Foundation
import ImageIO

/// The website's folder. Each published note has a folder in `notes` holding a copy of its text, so later edits stay private.
///
///     notes/albums/note.json         which note this is, its title, and what kind of page it makes
///     notes/albums/2024-05-04.md     one version of the text; the last one is current
///     notes/albums/media/cover.jpg
///
/// In these copies a link is `[[ID|words]]`, or `[[ID]]` when the note only had the number. The website turns it into a
/// link when that note is published, else into its words.
public struct Site {
    public enum Kind: String, Codable, CaseIterable {
        case writing, list, home

        /// The page a note makes, decided by its place. Only the note named Home changes the main page. Nil when the note must be moved first.
        public init?(of note: Note) {
            if note.title == "Home" { self = .home; return }
            switch note.place {
            case .essays: self = .writing
            case .lists: self = .list
            case .journal, .reading, .ideas: return nil
            }
        }
    }

    public struct Record: Codable, Equatable {
        public var id: String
        /// The note's file name without its ending.
        public var file: String
        public var title: String
        public var kind: Kind
        /// The day the note was started, as `2024-05-04`.
        public var started: String
    }

    public enum Problem: LocalizedError, Equatable {
        case isPrivate, isEmpty, notPublished, homeExists(String), picture(String)
        public var errorDescription: String? {
            switch self {
            case .isPrivate: "This note is tagged #private. Remove the tag to publish it."
            case .isEmpty: "This note has no text to publish."
            case .notPublished: "This note isn’t published."
            case .homeExists(let title): "“\(title)” is already the home page. Unpublish it first."
            case .picture(let name): "The picture \(name) can’t be published. Save it as a JPEG or PNG and try again."
            }
        }
    }

    /// What publishing a note would put on the website. Nothing has been written yet.
    public struct Proposal {
        public let slug: String
        public let title: String
        public let text: String
        /// The kind of page it is now; nil when it is not published.
        public let published: Kind?
        /// Whether most of its text is a list.
        public let looksLikeList: Bool
        /// Links that show as words only, because the note they go to is not published.
        public let unlinked: [String]
        /// Links that are only a number and go to notes that are not published. Nothing shows for them.
        public let leftOut: [String]
        public let missingPictures: [String]
        /// List items that differ from the version published last.
        public let added: Int, removed: Int
        fileprivate let record: Record
        fileprivate let pictures: [(name: String, file: URL)]
    }

    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public var exists: Bool { FileManager.default.fileExists(atPath: notes.path) }
    private var notes: URL { folder.appendingPathComponent("notes") }
    private func place(_ slug: String) -> URL { notes.appendingPathComponent(slug) }

    // MARK: What is published

    public func records() -> [String: Record] {
        var records: [String: Record] = [:]
        for slug in (try? FileManager.default.contentsOfDirectory(atPath: notes.path)) ?? [] {
            guard let data = try? Data(contentsOf: place(slug).appendingPathComponent("note.json")) else { continue }
            records[slug] = try? JSONDecoder().decode(Record.self, from: data)
        }
        return records
    }

    /// The published copy of a note. It is still found after the note was renamed.
    public func published(_ note: Note, in store: NoteStore) -> (slug: String, record: Record)? { Self.published(note, store, records()) }

    /// The files of all notes on the website.
    public func published(in store: NoteStore) -> Set<String> {
        let records = records()
        guard !records.isEmpty else { return [] }
        return Set(store.find("", order: .created).filter { Self.published($0, store, records) != nil }.map(\.file))
    }

    private static func published(_ note: Note, _ store: NoteStore, _ records: [String: Record]) -> (slug: String, record: Record)? {
        if let same = records.first(where: { $0.value.file == note.stem && ($0.value.id == note.siteID || note.id == nil) }) { return (same.key, same.value) }
        // Two notes can have one ID. The copy belongs to the note that still has its name.
        return records.first { $0.value.id == note.siteID && !store.hasFile(named: $0.value.file) }.map { ($0.key, $0.value) }
    }

    private func versions(_ slug: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: place(slug).path)) ?? []).filter { $0.hasSuffix(".md") }.sorted()
    }

    // MARK: Publishing

    public func propose(_ file: String, from store: NoteStore, now: Date = Date()) throws -> Proposal {
        guard let note = store.note(file), let markdown = store.markdown(file) else { throw Problem.isEmpty }
        if Tag.isOn(note.page.everything, "#private") { throw Problem.isPrivate }
        let (heading, body) = PublishedText.clean(markdown)
        let records = records(), own = Self.published(note, store, records)
        let title = heading ?? (note.title.isEmpty ? note.stem : note.title)
        let slug = own?.slug ?? Self.freeSlug(title, id: note.siteID, taken: Set(records.keys))

        var unlinked: [String] = [], leftOut: [String] = [], missing: [String] = [], pictures: [(name: String, file: URL)] = []
        var text = PublishedText.replaceLinks(in: body) { target in
            let digits = target.prefix { $0.isASCII && $0.isNumber }
            let hasID = digits.count == 12
            let words = hasID ? target.dropFirst(12).trimmingCharacters(in: .whitespaces) : target
            let found = store.resolve(target)
            let copy = found.flatMap { Self.published($0, store, records) }
            if copy == nil, found?.file != note.file {
                if words.isEmpty { leftOut.append(found.map { $0.title.isEmpty ? $0.stem : $0.title } ?? target) } else { unlinked.append(words) }
            }
            guard let id = copy?.record.id ?? found?.siteID ?? (hasID ? String(digits) : nil) else { return words }
            return words.isEmpty ? "[[\(id)]]" : "[[\(id)|\(words)]]"
        }
        text = PublishedText.replacePictures(in: text) { path in
            let root = store.folder.standardizedFileURL.path + "/"
            let files = [path, path.removingPercentEncoding ?? path].map { store.folder.appendingPathComponent($0).standardizedFileURL }
            guard let file = files.first(where: { $0.path.hasPrefix(root) && FileManager.default.fileExists(atPath: $0.path) }) else { missing.append(path); return nil }
            let inside = String(file.path.dropFirst(root.count))
            let name = (inside.hasPrefix("media/") ? String(inside.dropFirst(6)) : inside)
                .replacingOccurrences(of: #"[^A-Za-z0-9._@-]+"#, with: "-", options: .regularExpression)
            if !pictures.contains(where: { $0.name == name }) { pictures.append((name, file)) }
            return "media/" + name
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem.isEmpty }

        let before = versions(slug).last.flatMap { try? String(contentsOf: place(slug).appendingPathComponent($0), encoding: .utf8) }.map(PublishedText.items) ?? []
        let items = PublishedText.items(text)
        let lines = text.split(whereSeparator: \.isNewline).count
        // An ID can hold a date still to come.
        let today = Self.day(now), started = [note.created.prefix(4), note.created.dropFirst(4).prefix(2), note.created.dropFirst(6).prefix(2)].joined(separator: "-")
        return Proposal(slug: slug, title: title, text: text, published: own?.record.kind, looksLikeList: items.count >= 3 && items.count * 2 >= lines,
                        unlinked: Self.unique(unlinked), leftOut: Self.unique(leftOut), missingPictures: Self.unique(missing),
                        added: Set(items).subtracting(before).count, removed: Set(before).subtracting(items).count,
                        record: Record(id: note.siteID, file: note.stem, title: title, kind: .writing, started: min(started, today)), pictures: pictures)
    }

    /// Whether the website shows what publishing this note now would put there. Nil when the note cannot be published as it is.
    /// A picture that was replaced by another with the same name is not noticed.
    public func isCurrent(_ file: String, from store: NoteStore) -> Bool? {
        guard exists, let note = store.note(file), let kind = Kind(of: note), let proposal = try? propose(file, from: store) else { return nil }
        guard proposal.published == kind, records()[proposal.slug]?.title == proposal.title, let last = versions(proposal.slug).last else { return false }
        return (try? String(contentsOf: place(proposal.slug).appendingPathComponent(last), encoding: .utf8)) == proposal.text + "\n"
    }

    /// Writes the copy, then runs `finish`, which updates the website. If either fails, what was published before stays.
    /// A list keeps its previous version when `keepsPrevious` is true, with at most one version a day. Other pages have only one.
    public func publish(_ proposal: Proposal, as kind: Kind, keepsPrevious: Bool, on date: Date = Date(), finish: () throws -> Void) throws {
        if kind == .home, let other = records().first(where: { $0.key != proposal.slug && $0.value.kind == .home }) { throw Problem.homeExists(other.value.title) }
        try change(proposal.slug, finish) { place in
            let files = FileManager.default
            let media = place.appendingPathComponent("media")
            try files.createDirectory(at: media, withIntermediateDirectories: true)
            let today = Self.day(date) + ".md", last = versions(proposal.slug).last
            let isNew = last == nil || kind == .list && keepsPrevious
            // The clock may be behind the last version.
            try Data((proposal.text + "\n").utf8).write(to: place.appendingPathComponent(isNew ? max(today, last ?? today) : last!))
            for picture in proposal.pictures { try Self.copyPicture(picture.file, to: media.appendingPathComponent(picture.name)) }
            var record = proposal.record
            record.kind = kind
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(record).write(to: place.appendingPathComponent("note.json"))
            // Pictures that no version shows any more are not left on the website.
            let texts = try versions(proposal.slug).map { try String(contentsOf: place.appendingPathComponent($0), encoding: .utf8) }
            for name in try files.contentsOfDirectory(atPath: media.path) where !texts.contains(where: { $0.contains("<media/\(name)>") }) {
                try files.removeItem(at: media.appendingPathComponent(name))
            }
            if try files.contentsOfDirectory(atPath: media.path).isEmpty { try files.removeItem(at: media) }
        }
    }

    /// Makes a copy of the website's folder in which the note is published. The website itself is untouched.
    public func preview(_ proposal: Proposal, as kind: Kind, keepsPrevious: Bool, in copy: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: folder.path) where ![".git", "dist", "dist.new"].contains(name) {
            try files.copyItem(at: folder.appendingPathComponent(name), to: copy.appendingPathComponent(name))
        }
        try Site(folder: copy).publish(proposal, as: kind, keepsPrevious: keepsPrevious) {}
    }

    public func unpublish(_ slug: String, finish: () throws -> Void) throws {
        guard records()[slug] != nil else { throw Problem.notPublished }
        try change(slug, finish) { try FileManager.default.removeItem(at: $0) }
    }

    /// Changes one note's folder, and puts it back as it was when anything fails.
    private func change(_ slug: String, _ finish: () throws -> Void, _ work: (URL) throws -> Void) throws {
        let files = FileManager.default, place = place(slug)
        let backup = files.temporaryDirectory.appendingPathComponent("offshoot-site-" + UUID().uuidString)
        let existed = files.fileExists(atPath: place.path)
        if existed { try files.copyItem(at: place, to: backup) }
        defer { try? files.removeItem(at: backup) }
        do {
            try work(place)
            try finish()
        } catch {
            try? files.removeItem(at: place)
            if existed { try files.copyItem(at: backup, to: place) }
            throw error
        }
    }

    /// Copies a picture without the place it was taken.
    private static func copyPicture(_ from: URL, to: URL) throws {
        let ending = from.pathExtension.lowercased()
        if ["gif", "svg", "webp"].contains(ending) {
            try? FileManager.default.removeItem(at: to)
            return try FileManager.default.copyItem(at: from, to: to)
        }
        guard ["jpg", "jpeg", "png"].contains(ending), let source = CGImageSourceCreateWithURL(from as CFURL, nil), let type = CGImageSourceGetType(source),
              let copy = CGImageDestinationCreateWithURL(to as CFURL, type, 1, nil),
              CGImageDestinationCopyImageSource(copy, source, [kCGImageMetadataShouldExcludeGPS: true] as CFDictionary, nil) else { throw Problem.picture(from.lastPathComponent) }
    }

    // MARK: Names

    private static func freeSlug(_ title: String, id: String, taken: Set<String>) -> String {
        let plain = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
        let words = plain.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let stem = words.isEmpty ? id : String(words.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        // The website's own pages.
        let taken = taken.union(["index", "writing", "lists"])
        var slug = stem, number = 2
        while taken.contains(slug) { slug = "\(stem)-\(number)"; number += 1 }
        return slug
    }

    private static func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    private static func unique(_ names: [String]) -> [String] { names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

extension NoteStore {
    /// Whether a note has this file name, without its ending.
    func hasFile(named stem: String) -> Bool { Note.endings.contains { note("\(stem).\($0)") != nil } }
}

/// Turns a note's Markdown into what may be public.
enum PublishedText {
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static let code = pattern(#"```[\s\S]*?(?:```|\z)|`[^`\n]+`"#)
    private static let picture = pattern(#"!\[([^\]\n]*)\]\(\s*<?((?!https?:|data:)[^)>\n]+?)>?(?:\s+"[^"\n]*")?\s*\)"#)

    private static func matches(_ line: String, _ pattern: String) -> Bool { line.range(of: pattern, options: .regularExpression) != nil }

    /// Takes out metadata and lines of tags, wherever they are, and the title, which is returned apart.
    static func clean(_ markdown: String) -> (title: String?, text: String) {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var kept: [String] = [], index = 0, isCode = false
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("```") { isCode.toggle() }
            if !isCode {
                if let end = metadata(lines, at: index) { index = end; continue }
                if matches(line, #"^(uid: *\[\[|publish(_secret)?: *(true|false)|tags: *(#|\[|$))"#) || matches(line, #"^\s*#[\w/-]+(\s+#[\w/-]+)*\s*$"#) { index += 1; continue }
            }
            kept.append(line)
            index += 1
        }
        func isEdge(_ line: String?) -> Bool { line.map { $0.allSatisfy(\.isWhitespace) } ?? false }
        while isEdge(kept.first) { kept.removeFirst() }
        while isEdge(kept.last) || kept.last?.trimmingCharacters(in: .whitespaces) == "---" { kept.removeLast() }
        var title: String?
        if let first = kept.first, matches(first, #"^#[ \t]+\S"#) {
            title = first.replacingOccurrences(of: #"^#[ \t]+(\d{12}\s+)?|[ \t#]+$"#, with: "", options: .regularExpression)
            kept.removeFirst()
        }
        return (title?.isEmpty == true ? nil : title, kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Where a `---` block of `key: value` lines that starts here ends. It must have a key this app knows, so that ordinary text under a line stays.
    private static func metadata(_ lines: [String], at start: Int) -> Int? {
        func isRule(_ index: Int) -> Bool { index < lines.count && lines[index].trimmingCharacters(in: .whitespaces) == "---" }
        guard isRule(start) else { return nil }
        var end = start + 1, isKnown = false, last = end
        while end < lines.count {
            if matches(lines[end], #"^[A-Za-z_][\w-]*:(\s|$)"#) {
                if matches(lines[end], #"^(uid|tags|publish|publish_secret):"#) { isKnown = true }
                end += 1
                last = end
            } else if end > start + 1, matches(lines[end], #"^\s*- |^\s+\S"#) { end += 1 } else { break }
        }
        guard isKnown else { return nil }
        // Indented lines and lists belong to the block only when it is closed.
        return isRule(end) ? end + 1 : last
    }

    private static func replace(_ found: [(range: NSRange, text: String)], in text: String) -> String {
        let result = NSMutableString(string: text)
        for (range, new) in found.reversed() { result.replaceCharacters(in: range, with: new) }
        return result as String
    }

    private static func codeRanges(_ text: String) -> [NSRange] { code.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range) }

    static func replaceLinks(in text: String, _ new: (String) -> String) -> String {
        let code = codeRanges(text)
        let links = Links.all(in: text).filter { link in !code.contains { NSIntersectionRange($0, link.range).length > 0 } }
        return replace(links.map { ($0.range, new($0.target)) }, in: text)
    }

    /// Gives pictures from the notes folder a new path, or drops them when `path` returns nil.
    static func replacePictures(in text: String, _ path: (String) -> String?) -> String {
        let ns = text as NSString, code = codeRanges(text)
        let found = picture.matches(in: text, range: NSRange(location: 0, length: ns.length)).filter { match in !code.contains { NSIntersectionRange($0, match.range).length > 0 } }
        return replace(found.map { match in
            (match.range, path(ns.substring(with: match.range(at: 2))).map { "![\(ns.substring(with: match.range(at: 1)))](<\($0)>)" } ?? "")
        }, in: text)
    }

    /// The outer items of the lists in a text, without the addresses they link to.
    static func items(_ text: String) -> [String] {
        ChangeLog.without(text).components(separatedBy: "\n").compactMap { line in
            guard let marker = line.range(of: #"^([-*+]|\d+[.)])\s+"#, options: .regularExpression) else { return nil }
            let item = line[marker.upperBound...].replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            return item.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }
}
