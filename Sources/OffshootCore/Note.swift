import Foundation

/// A Markdown file named after its title. Notes made in The Archive also have an ID in front: `202408010138 Some title.md`.
public struct Note {
    public internal(set) var file: String { didSet { readName(); index = Index(stem, page) } }
    public internal(set) var page: Page { didSet { isEdited = true; index = Index(stem, page) } }
    /// The note's own text, as shown.
    public var text: String { page.body.text }
    public internal(set) var modified: Date
    /// When the note was made, as `yyyyMMddHHmm`: its ID when it has one, else the file's creation date.
    public private(set) var created: String
    private let fileCreated: String
    private let made: Date
    /// The file's content when it was last read or written; nil when the note has no file.
    var saved: String?
    var history = History()
    /// The Markdown ending this note had until something Markdown cannot hold was added. It returns once the note is plain again.
    var markdownEnding: String?
    /// Whether the page changed since it was last read or written.
    var isEdited: Bool
    var fileDate: Date?
    /// Whether the change to save is not the writer's, so that the file keeps its date.
    var keepsDate = false
    /// The text a forked note starts with. While it is set, the file is named after the note's heading.
    var draft: String?

    public private(set) var id: String?
    public private(set) var title = ""
    /// Whether the note stays at the top of the list, which its `#pinned` tag says.
    public var isPinned: Bool { index.isPinned }
    /// Whether its `#private` tag keeps it on this device.
    public var isPrivate: Bool { Tag.isOn(page.everything, "#private") }
    /// What the note is about. A note without a topic is unfinished.
    public var topic: String? { index.topic }
    /// What the note is for.
    public var place: Place { index.place }
    /// File name and text, lowercased and without accents, for searching.
    var searchable: [UInt8] { index.searchable }
    private var index: Index

    /// What is found by reading a whole note. Each change of the note starts a new one, and it is read only once a search or the list asks, so typing does not wait for it.
    /// Used on the main thread.
    private final class Index {
        private let stem: String, page: Page
        init(_ stem: String, _ page: Page) { (self.stem, self.page) = (stem, page) }
        private lazy var everything = Note.fold(stem + "\n" + page.everything)
        private lazy var hasPlace = Search.contains(everything, Array("#place/".utf8))
        lazy var searchable = hasPlace ? Note.fold(stem + "\n" + Place.removed(from: page.body.everything) + "\n" + { var rest = Page(overflow: page.overflow, rounds: page.rounds); rest.loose = page.loose; return rest.everything }()) : everything
        /// Shown above the text, so it is asked at every key and reads only the note's own text.
        lazy var place = Place.of(page.body.text)
        lazy var isPinned = Search.contains(searchable, Array(Tag.pinned.utf8)) && Tag.isOn(page.body.text, Tag.pinned)
        lazy var topic = Search.contains(searchable, Array("#topic/".utf8)) ? Topic.name(in: page.body.text) : nil
    }

    init(file: String, page: Page, modified: Date, created: Date, saved: String? = nil, fileDate: Date? = nil, draft: String? = nil) {
        (self.file, self.page, self.modified) = (file, page, modified)
        isEdited = saved == nil
        made = created
        fileCreated = Self.stamp.string(from: created)
        self.created = fileCreated
        (self.saved, self.fileDate, self.draft) = (saved, fileDate, draft)
        index = Index(Self.stem(file), page)
        readName()
    }

    private mutating func readName() {
        let stem = Self.stem(file)
        let digits = stem.prefix { $0.isASCII && $0.isNumber }
        let rest = stem.dropFirst(digits.count)
        let hasID = digits.count == 12 && (rest.isEmpty || rest.first == " ")
        id = hasID ? String(digits) : nil
        created = id ?? fileCreated
        title = hasID ? rest.trimmingCharacters(in: .whitespaces) : stem
    }

    private static let stamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMddHHmm"
        return format
    }()

    var stem: String { Self.stem(file) }
    /// Names this note on the website, whatever its title. Notes without an ID use the second their file was made.
    var siteID: String {
        if let id { return id }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMddHHmmss"
        return format.string(from: made)
    }
    var needsSave: Bool { isEdited && !isUnused && saved != contents }
    /// A new note that nothing has been written in.
    public var isEmptyDraft: Bool { isUnused }
    public static func isNote(_ url: URL) -> Bool { endings.contains(url.pathExtension.lowercased()) }
    var isUnused: Bool { saved == nil && text == draft && page.isPlain }

    static let endings = [PageFile.ending, "md", "txt"]
    static func holdsPages(_ file: String) -> Bool { (file as NSString).pathExtension.lowercased() == PageFile.ending }

    /// What the note's file holds. A Markdown note is always plain: `NoteStore.change` gives it the new file type otherwise.
    var contents: String { Self.holdsPages(file) ? PageFile.write(page) : text }
    static func page(from contents: String, file: String) -> Page { holdsPages(file) ? PageFile.read(contents) : Page(body: Content(contents)) }

    /// The first line of the body that is not the title. The ID that old headings start with is left out.
    public var preview: String {
        let body = Markdown.frontMatter(of: text).map { (text as NSString).substring(from: NSMaxRange($0)) } ?? text
        let line = Markdown.lines(of: body).lazy.flatMap { $0.split(whereSeparator: \.isNewline) }
            .map { ($0.contains("#") ? Place.removed(from: String($0)) : String($0)).trimmingCharacters(in: CharacterSet(charactersIn: "# \t")) }
            .map { $0.replacingOccurrences(of: #"^\d{12} +(?=\S)"#, with: "", options: .regularExpression) }
            .first { !$0.isEmpty && $0.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }?
            .replacingOccurrences(of: #"^([-*+>]|\d+\.) (\[[ xX]\] )?"#, with: "", options: .regularExpression)
        return Emphasis.removed(from: line ?? "").replacingOccurrences(of: "`", with: "")
    }

    static func stem(_ file: String) -> String { (file as NSString).deletingPathExtension }

    public static func fold(_ text: String) -> [UInt8] {
        Array((text.utf8.allSatisfy { $0 < 128 } ? text : text.folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "’", with: "'")).lowercased().utf8)
    }

    /// Removes characters that file names cannot hold.
    static func clean(_ title: String) -> String {
        var name = title.replacingOccurrences(of: "[/:\\\\]", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "[\\[\\]]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return String(name.prefix(120)).trimmingCharacters(in: .whitespaces)
    }
}

public enum Markdown {
    private static let front = try! NSRegularExpression(pattern: #"\A---\r?\n(?:.*\r?\n)*?---[ \t]*(?:\r?\n|\z)"#)
    private static let heading = try! NSRegularExpression(pattern: #"^#[ \t]+(.*)$"#, options: .anchorsMatchLines)

    /// Lines read one at a time, so that looking at the first few does not read a whole note.
    static func lines(of text: String) -> some Sequence<Substring> {
        sequence(state: text[...]) { rest in
            guard !rest.isEmpty else { return nil }
            let end = rest.utf8.firstIndex(of: 10) ?? rest.endIndex
            defer { rest = end == rest.endIndex ? "" : rest[rest.utf8.index(after: end)...] }
            return rest[..<end]
        }
    }

    /// The `---` block at the top of a note.
    public static func frontMatter(of text: String) -> NSRange? {
        guard text.hasPrefix("---") else { return nil }
        return front.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))?.range
    }

    /// The text of the note's first `#` heading.
    public static func headingText(of text: String) -> NSRange? {
        let start = frontMatter(of: text).map(NSMaxRange) ?? 0
        return heading.firstMatch(in: text, range: NSRange(location: start, length: (text as NSString).length - start))?.range(at: 1)
    }

    /// Where the caret goes in a note that has not been visited: after the front matter and the heading.
    public static func bodyStart(of text: String) -> Int {
        let ns = text as NSString
        let heading = headingText(of: text)
        if let heading, heading.length == 0 { return heading.location } // a note that has no title yet
        let top = heading.map(NSMaxRange) ?? frontMatter(of: text).map(NSMaxRange) ?? 0
        var start = top
        while start < ns.length, [10, 13].contains(ns.character(at: start)) { start += 1 }
        // In a note that has only a tag so far, the writing goes above it.
        return start > top + 2 && Tag.lines(text).contains { $0.range.location == start } ? top + 2 : start
    }
}
