import Foundation

public enum NoteOrder: String { case created, modified }

/// The notes in one folder. Edits stay in memory until `save()`, and only edited notes are ever written.
public final class NoteStore {
    public let folder: URL
    private(set) var notes: [String: Note] = [:] { didSet { byTarget = nil } }
    private var byTarget: [String: String]?
    /// Files listed in the folder that have not been read yet.
    public private(set) var unread: [String: String] = [:]
    /// How often a file was written, renamed or removed here.
    public private(set) var diskChanges = 0
    /// How often notes changed other than by an edit: another program changed the folder, a conflict kept another version, a note was created or moved to the Trash, or a link to a discarded draft was removed.
    /// A window that remembers the count it showed last can tell whether it missed any.
    public internal(set) var otherChanges = 0
    /// The files of the notes on the website, for searches.
    public var published: Set<String> = []
    private let now: () -> Date
    /// Another app syncs this folder, so files are read and written through the system's file coordination.
    private let isShared: Bool
    /// Older copies of the notes, which the change log is made from.
    public private(set) lazy var copies = Copies(folder: folder, isShared: isShared)

    public init(folder: URL, isShared: Bool = false, readsNow: Bool = true, now: @escaping () -> Date = Date.init) throws {
        self.folder = folder
        self.isShared = isShared
        self.now = now
        guard readsNow else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    /// File names on a Mac ignore case, so keys do too.
    private static func key(_ file: String) -> String { file.precomposedStringWithCanonicalMapping.lowercased() }

    public func note(_ file: String) -> Note? { notes[Self.key(file)] }
    public var count: Int { notes.count }

    // MARK: Finding

    public func find(_ query: String, order: NoteOrder) -> [Note] {
        let found: [Note]
        if let target = linked(query) {
            found = notes.values.filter { $0.file == target.file || links($0, to: target) }
        } else {
            let (rest, isPublished) = Search.takingPublished(from: query), (words, place) = Place.taking(from: rest), search = Search(words)
            found = notes.values.filter { !$0.isUnused && (place == nil || $0.place == place) && (!isPublished || published.contains($0.file)) && search.matches($0.searchable) }
        }
        switch order {
        case .created: return found.sorted { ($0.created, $0.file) > ($1.created, $1.file) }
        case .modified: return found.sorted { $0.modified > $1.modified }
        }
    }

    /// Notes to go to while a name is typed: titles that start with it, then titles with every word, then notes with the words in their text. Among equals, the notes visited last come first, then those changed last.
    public func going(to query: String, recent: [String]) -> [Note] {
        let typed = Note.fold(query.trimmingCharacters(in: .whitespaces)), search = Search(query)
        let visits = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        func rank(_ note: Note) -> Int { let title = Note.fold(note.title); return title.starts(with: typed) ? 0 : search.matches(title) ? 1 : 2 }
        return find(query, order: .modified).enumerated().map { (rank($1), visits[$1.file] ?? .max, $0, $1) }
            .sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map(\.3)
    }

    /// What the note list shows: pinned notes come first, except in a search. A search for the links to a note starts with that note.
    public func listed(_ query: String, order: NoteOrder) -> [Note] {
        let found = find(query, order: order)
        if let target = linked(query) { return found.filter { $0.file == target.file } + found.filter { $0.file != target.file } }
        return query.allSatisfy(\.isWhitespace) ? found.filter(\.isPinned) + found.filter { !$0.isPinned } : found
    }

    /// The note in a search such as `[[Some title]]`, which finds that note and every note that links to it.
    public func linked(_ query: String) -> Note? {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard query.hasPrefix("[["), query.hasSuffix("]]"), query.count > 4 else { return nil }
        return resolve(String(query.dropFirst(2).dropLast(2)))
    }

    private func links(_ note: Note, to target: Note) -> Bool {
        (target.id.map { Search.contains(note.searchable, Note.fold("[[" + $0)) } ?? false)
            || Search.contains(note.searchable, Note.fold("[[" + target.title + "]]"))
    }

    /// What a link to this note should say: its title, or something more exact when another note has the same title.
    public func linkTarget(for note: Note) -> String {
        for target in [note.title, note.stem] where !target.isEmpty && resolve(target)?.file == note.file { return target }
        return note.id ?? note.stem
    }

    /// The note a search is most likely after: one whose ID or title is, or starts with, the query.
    public func best(for query: String, in results: [Note]) -> Note? {
        if let target = linked(query) { return target }
        let query = Note.fold(query.trimmingCharacters(in: .whitespaces))
        guard !query.isEmpty else { return nil }
        return results.first { Note.fold($0.title) == query || $0.id.map { Array($0.utf8) == query } ?? false }
            ?? results.first { Note.fold($0.title).starts(with: query) || $0.searchable.starts(with: query) }
    }

    public func titled(_ title: String) -> Note? {
        let title = Note.fold(Note.clean(title))
        return notes.values.filter { Note.fold($0.title) == title }.max { $0.file < $1.file }
    }

    /// The note a `[[link]]` points at: by the ID it starts with, else by name.
    public func resolve(_ target: String) -> Note? {
        if byTarget == nil {
            var index: [String: String] = [:]
            // Shortest name wins, so an "(other version)" copy never takes over a link.
            let byLength = notes.sorted { ($0.key.count, $0.key) > ($1.key.count, $1.key) }
            for (key, note) in byLength { index[Self.key(note.title)] = key }
            for (key, note) in byLength { index[Self.key(note.stem)] = key }
            for (key, note) in byLength { if let id = note.id { index[id] = key } }
            byTarget = index
        }
        let digits = target.prefix { $0.isASCII && $0.isNumber }
        let key = (digits.count == 12 ? byTarget?[String(digits)] : nil) ?? byTarget?[Self.key(target)]
        return key.flatMap { notes[$0] }
    }

    /// Rows for the `[[` list: titles that match, then "create", then notes whose text matches.
    public func choices(for query: String, excluding file: String?, limit: Int = 7) -> [Choice] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let others = find(query, order: query.isEmpty ? .modified : .created).filter { $0.file != file }
        guard !query.isEmpty else { return others.prefix(limit).map(Choice.init) }
        let needle = Note.fold(query), search = Search(query)
        func rank(_ note: Note) -> Int {
            let title = Note.fold(note.title)
            return title == needle ? 0 : title.starts(with: needle) ? 1 : search.matches(title) || note.searchable.starts(with: needle) ? 2 : 3
        }
        let ranked = others.map { (rank($0), $0) }
        let titles = (0...2).flatMap { level in ranked.filter { $0.0 == level } }
        let create = Search.couldBeTitle(query) && titled(query) == nil ? [Choice.create(title: query)] : []
        func rows(_ notes: [(Int, Note)], _ most: Int) -> [Choice] { notes.prefix(most).map { Choice($0.1) } }
        let first = rows(titles, limit - create.count) + create
        return first + rows(ranked.filter { $0.0 == 3 }, limit - first.count)
    }

    // MARK: Creating and editing

    /// Creates a note with a title, and its file.
    public func create(title: String, in place: Place = .journal) throws -> Note {
        let title = title.trimmingCharacters(in: .whitespaces), start = "# \(title)\n\n"
        let note = Note(file: freeFile(Note.clean(title), "." + PageFile.ending), page: Page(body: Content(place == .journal ? start : start + place.set(in: ""))), modified: now(), created: now())
        notes[Self.key(note.file)] = note
        otherChanges += 1
        try save()
        return self.note(note.file)!
    }

    /// Creates a note that starts with links to others. Returns where writing goes on.
    public func create(title: String, linkingTo files: [String]) throws -> (note: Note, caret: Int) {
        let targets = files.compactMap(note).map(linkTarget), made = try create(title: title)
        guard !targets.isEmpty else { return (made, Markdown.bodyStart(of: made.text)) }
        let text = made.text + targets.map { "[[\($0)]]" }.joined(separator: "\n") + "\n\n"
        let file = try update(made.file, text: text)
        try save()
        return (note(file)!, (text as NSString).length)
    }

    /// Creates a note that has no title yet. It gets a file once something is written in it.
    /// `tag` goes on its last line, as the address does in a note about a web page. A draft given a title still has no file until then.
    public func createDraft(title: String = "", tag: String? = nil, in place: Place = .journal) -> Note {
        let name = Note.clean(title)
        let start = "# " + title + (tag.map { "\n\n" + $0 } ?? ""), text = place == .journal ? start : tag == nil ? place.set(in: start) : start + place.set(in: "")
        let note = Note(file: freeFile(name.isEmpty ? "Untitled" : name, "." + PageFile.ending), page: Page(body: Content(text)), modified: now(), created: now(), draft: text)
        notes[Self.key(note.file)] = note
        return note
    }

    /// `stem`, or `stem 2`, `stem 3`… when another note has the name, whatever its file type.
    private func freeFile(_ stem: String, _ ending: String, replacing current: String? = nil) -> String {
        func isTaken(_ stem: String) -> Bool {
            Note.endings.contains { ending in
                let file = "\(stem).\(ending)"
                return Self.key(file) != current.map(Self.key) && (note(file) != nil || FileManager.default.fileExists(atPath: url(file).path))
            }
        }
        var free = stem
        var number = 2
        while isTaken(free) { free = "\(stem) \(number)"; number += 1 }
        return free + ending
    }

    /// Changes a note's page. A Markdown note that gets something Markdown cannot hold becomes a note of the new type.
    /// Returns the note's file name, which that changes.
    @discardableResult
    func change(_ file: String, as kind: History.Edit? = .command, keepsDate: Bool = false, _ edit: (inout Page) throws -> Void) throws -> String {
        let key = Self.key(file)
        guard let note = notes[key] else { return file }
        var page = note.page
        try edit(&page)
        page.settlePoints()
        guard page != note.page else { return note.file }
        let date = keepsDate ? note.modified : now()
        let index = byTarget // only names matter to it, so typing does not rebuild it
        defer { if notes[key] != nil { byTarget = index } }
        let holdsPages = Note.holdsPages(note.file)
        if let ending = !holdsPages && !page.isPlain ? PageFile.ending : holdsPages && page.isPlain ? note.markdownEnding : nil {
            let new = freeFile(note.stem, "." + ending, replacing: note.file)
            try renameOnDisk(note, to: new)
            var moved = note
            moved.file = new
            moved.markdownEnding = holdsPages ? nil : (note.file as NSString).pathExtension
            if let kind { moved.history.record(note.page, before: kind, at: date) }
            moved.page = page
            moved.modified = date
            notes[key] = nil
            notes[Self.key(new)] = moved
            return new
        }
        if let kind { notes[key]?.history.record(note.page, before: kind, at: date) }
        notes[key]?.page = page
        notes[key]?.modified = date
        notes[key]?.keepsDate = keepsDate && (note.keepsDate || !note.needsSave)
        return note.file
    }

    /// Changes what the store remembers about a note besides its page.
    func amend(_ file: String, _ change: (inout Note) -> Void) { if notes[Self.key(file)] != nil { change(&notes[Self.key(file)]!) } }

    private func renameOnDisk(_ note: Note, to file: String) throws {
        guard note.saved != nil else { return }
        diskChanges += 1
        let (old, new) = (url(note.file), url(file))
        guard isShared else {
            if Darwin.rename(old.path, new.path) != 0 { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: new.path]) }
            return
        }
        try Self.coordinate { coordinator, error, run in
            coordinator.coordinate(writingItemAt: old, options: .forMoving, writingItemAt: new, options: .forReplacing, error: &error) { from, to in
                run {
                    if Darwin.rename(from.path, to.path) != 0 { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: new.path]) }
                    coordinator.item(at: from, didMoveTo: to)
                }
            }
        }
    }

    /// Typing: replaces part of the text and moves passages along. `joining` is the passage being written, if any. Returns the note's file name.
    public func type(_ file: String, part: Part = .body, replacing range: NSRange, with text: String, joining: NSRange? = nil, session: Int? = nil) throws -> String {
        let typing = History.Edit.typing(part: part, range: range, length: (text as NSString).length, isNewLine: text.contains(where: \.isNewline))
        return try change(file, as: session.map(History.Edit.session) ?? typing) { $0[part].replace(range, with: text, joining: joining) }
    }

    /// Carries out a command on a passage. Returns the note's file name and where the passage or text now is.
    public func perform(_ command: Command, on file: String, by author: Author, session: Int? = nil) throws -> (file: String, range: NSRange) {
        var range = NSRange(location: 0, length: 0)
        let file = try change(file, as: session.map(History.Edit.session) ?? .command) { range = try $0.perform(command, by: author) }
        return (file, range)
    }

    /// Inserts copied text together with the passages in it.
    public func paste(_ content: Content, into file: String, part: Part, replacing range: NSRange) throws -> String {
        try change(file) { $0[part].insert(content, replacing: range) }
    }

    /// Takes back everything done in a session.
    public func cancel(_ session: Int, on file: String) throws -> String {
        guard var history = note(file)?.history, let page = history.cancel(session) else { return file }
        let file = try change(file, as: nil) { $0 = page }
        notes[Self.key(file)]?.history = history
        return file
    }

    /// Ends a session. One that changed nothing leaves nothing to undo.
    public func end(_ session: Int, on file: String) {
        guard let page = note(file)?.page else { return }
        notes[Self.key(file)]?.history.end(session, at: page)
    }

    /// Makes typing that goes on from here part of the last step.
    public func goOn(at place: Int, in file: String) { let date = now(); amend(file) { $0.history.goOn(at: place, in: .body, date: date) } }

    /// Drops passages whose text was deleted, once the caret has left them. This belongs to the deletion, so it is not a step of its own.
    public func tidy(_ file: String, part: Part, caret: Int) throws -> String {
        try change(file, as: nil) { $0[part].spans.removeAll { $0.range.length == 0 && $0.range.location != caret } }
    }

    public func canUndo(_ file: String) -> Bool { note(file)?.history.past.isEmpty == false }
    public func canRedo(_ file: String) -> Bool { note(file)?.history.future.isEmpty == false }

    /// Undoes the last step. Returns the note's file name, and the part and text it changed.
    public func undo(_ file: String, keepsDate: Bool = false) throws -> (file: String, part: Part, range: NSRange)? { try step(file, keepsDate: keepsDate) { $0.undo(from: $1) } }
    public func redo(_ file: String) throws -> (file: String, part: Part, range: NSRange)? { try step(file) { $0.redo(from: $1) } }

    private func step(_ file: String, keepsDate: Bool = false, _ move: (inout History, Page) -> Page?) throws -> (file: String, part: Part, range: NSRange)? {
        guard let note = note(file) else { return nil }
        var history = note.history
        guard let page = move(&history, note.page) else { return nil }
        let part: Part = page.body != note.page.body ? .body : page.overflow != note.page.overflow ? .overflow : .points
        let range = Content.difference(note.page[part].text as NSString, page[part].text as NSString).new
        let file = try change(file, as: nil, keepsDate: keepsDate) { $0 = page }
        notes[Self.key(file)]?.history = history
        return (file, part, range)
    }

    /// Makes a note's text the given one, changing only what differs. Returns the note's file name.
    @discardableResult
    public func update(_ file: String, part: Part = .body, text: String, keepsDate: Bool = false) throws -> String {
        try change(file, keepsDate: keepsDate) { $0[part].change(NSRange(location: 0, length: $0[part].length), to: text) }
    }

    /// Puts a tag at the end of a note, or takes it out. Returns the note's file name.
    public func toggle(tag: String, on file: String) throws -> String {
        guard let text = note(file)?.text else { return file }
        return try update(file, text: Tag.isOn(text, tag) ? Tag.removed(tag, from: text) : Tag.added(tag, to: text))
    }

    /// The note as ordinary Markdown: the versions showing, without ghosted text and overflow, and with bold as other apps write it.
    public func markdown(_ file: String) -> String? { note(file).map { Emphasis.standard($0.page.body.withoutGhosts) } }

    /// Names a draft's file after its heading. Returns the new file name when it changed.
    public func settleDraftName(_ file: String) throws -> String? {
        guard let note = note(file), note.draft != nil, note.text != note.draft, let range = Markdown.headingText(of: note.text) else { return nil }
        return try move(note, title: (note.text as NSString).substring(with: range))
    }

    /// Ends the period in which a draft's file follows its heading.
    public func finishDraft(_ file: String) {
        if let note = note(file), note.draft != nil, note.text != note.draft { notes[Self.key(file)]?.draft = nil }
    }

    /// Renames a note, its heading when that was the same, and every link that uses its title.
    public func rename(_ file: String, to title: String) throws -> String? {
        guard var note = note(file) else { return nil }
        let new = Note.clean(title)
        guard !new.isEmpty, new != note.title else { return nil }
        let old = note.title
        if let range = Markdown.headingText(of: note.text), Note.clean((note.text as NSString).substring(with: range)) == old {
            try update(file, text: (note.text as NSString).replacingCharacters(in: range, with: title.trimmingCharacters(in: .whitespaces)))
            note = self.note(file)!
        }
        return try move(note, title: new)
    }

    /// Names a note after its heading, once its heading was edited. An ID in front of the heading is not part of the name.
    public func followHeading(_ file: String) throws -> String? {
        guard let note = note(file), note.draft == nil, let range = Markdown.headingText(of: note.text) else { return nil }
        var title = Note.clean((note.text as NSString).substring(with: range))
        if let id = note.id, title.hasPrefix(id) { title = Note.clean(String(title.dropFirst(id.count))) }
        return title.isEmpty || title == note.title ? nil : try move(note, title: title)
    }

    private func move(_ note: Note, title: String) throws -> String? {
        let title = Note.clean(title)
        let stem = [note.id, title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        guard !stem.isEmpty, stem != note.stem else { return nil }
        let ending = "." + (note.file as NSString).pathExtension
        let file = freeFile(stem, ending, replacing: note.file)
        guard file != note.file else { return nil }
        try renameOnDisk(note, to: file)
        copies.rename(note.stem, to: Note.stem(file))
        let pointing = links(to: note)
        var moved = note
        moved.file = file
        notes[Self.key(note.file)] = nil
        notes[Self.key(file)] = moved
        let target = linkTarget(for: moved)
        for (key, names) in pointing {
            let key = key == Self.key(note.file) ? Self.key(file) : key
            notes[key]?.page.relink(names.contains, to: target)
            notes[key]?.history.update { $0.relink(names.contains, to: target) }
        }
        return file
    }

    /// Links that name this note by its title. Links by ID are left alone: they never break.
    private func links(to note: Note) -> [(key: String, targets: Set<String>)] {
        let names = Set([note.title, note.stem].map(Self.key))
        return notes.compactMap { key, other in
            guard names.contains(where: { Search.contains(other.searchable, Note.fold("[[" + $0 + "]]")) }) else { return nil }
            let text = other.page.everything
            let targets = Set(Links.all(in: text).map(\.target).filter { names.contains(Self.key($0)) && resolve($0)?.file == note.file })
            return targets.isEmpty ? nil : (key, targets)
        }
    }

    /// Forgets a draft that nothing was written in, and removes the link that was made for it.
    public func discardUnusedDraft(_ file: String) -> Bool {
        guard let draft = note(file), draft.isUnused else { return false }
        let pointing = links(to: draft)
        notes[Self.key(file)] = nil
        for (key, targets) in pointing {
            guard let page = notes[key]?.page, let part = [Part.body, .overflow].first(where: { Links.all(in: page[$0].text).contains { targets.contains($0.target) } }),
                  let link = Links.all(in: page[part].text).last(where: { targets.contains($0.target) }) else { continue }
            let text = page[part].text as NSString
            var range = link.range
            if range.location > 0, text.character(at: range.location - 1) == 32 { range = NSRange(location: range.location - 1, length: range.length + 1) }
            notes[key]?.page[part].replace(range, with: "")
            otherChanges += 1
        }
        return true
    }

    #if os(macOS)
    /// In a Dropbox folder, macOS does not let an app put a file that another program wrote in the Trash, but it does let the app move the file out first.
    private static func moveToTrash(_ url: URL) throws {
        let files = FileManager.default
        do { try files.trashItem(at: url, resultingItemURL: nil) } catch CocoaError.fileWriteNoPermission {
            let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString), moved = folder.appendingPathComponent(url.lastPathComponent)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.moveItem(at: url, to: moved)
            do { try files.trashItem(at: moved, resultingItemURL: nil) } catch {
                try files.moveItem(at: moved, to: url)
                throw error
            }
            try? files.removeItem(at: folder)
        }
    }
    #endif

    public func trash(_ file: String) throws {
        guard let note = note(file) else { return }
        if note.saved != nil, FileManager.default.fileExists(atPath: url(note.file).path) {
            diskChanges += 1
            #if os(iOS)
            try Self.coordinate { coordinator, error, run in
                coordinator.coordinate(writingItemAt: url(note.file), options: .forDeleting, error: &error) { url in run { try FileManager.default.removeItem(at: url) } }
            }
            #else
            try Self.moveToTrash(url(note.file))
            #endif
        }
        notes[Self.key(file)] = nil
        otherChanges += 1
    }

    // MARK: Disk

    public func url(_ file: String) -> URL { folder.appendingPathComponent(file) }

    /// Saves every edited note it can, then reports the first that failed.
    public func save() throws {
        var failure: Error?
        for (key, note) in notes where note.needsSave {
            do { try save(note, key) } catch { failure = failure ?? error }
        }
        if let failure { throw failure }
    }

    private func save(_ note: Note, _ key: String) throws {
        let url = url(note.file)
        let contents = note.contents
        var index = byTarget // saving changes no names, so links are not looked up anew
        defer { byTarget = index }
        // Another program changed the file since it was read: keep its version beside this one.
        let disk = read(url)
        // A file that is there but cannot be read, such as one not downloaded yet, may hold changes: leave it alone.
        if disk == nil, FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        if let disk, disk != note.saved, disk != contents {
            let ending = "." + (note.file as NSString).pathExtension
            var copy = "\(note.stem) (other version)\(ending)"
            var number = 2
            while FileManager.default.fileExists(atPath: self.url(copy).path) { copy = "\(note.stem) (other version \(number))\(ending)"; number += 1 }
            try write(disk, to: self.url(copy))
            index = nil
            otherChanges += 1
            notes[Self.key(copy)] = Note(file: copy, page: Note.page(from: disk, file: copy), modified: now(), created: now(), saved: disk, fileDate: Self.date(self.url(copy)))
        }
        try write(contents, to: url)
        if note.keepsDate { try FileManager.default.setAttributes([.modificationDate: note.modified], ofItemAtPath: url.path) }
        notes[key]?.keepsDate = false
        notes[key]?.saved = contents
        notes[key]?.isEdited = false
        notes[key]?.fileDate = Self.date(url)
    }

    /// A file in the folder. `known` is the date of the copy the store held when this was listed as stale.
    public struct Entry {
        public let file: String
        public let modified: Date?
        let created: Date?
        var known: Date?
    }

    public static func list(_ folder: URL) throws -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles).filter(Note.isNote).map {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            return Entry(file: $0.lastPathComponent, modified: values?.contentModificationDate, created: values?.creationDate)
        }
    }

    /// Takes in a listing: forgets notes whose files are gone, and returns the files to read. Edited notes keep their edits; `save()` handles the conflict.
    public func accept(_ entries: [Entry], keeping open: Set<String> = []) -> [Entry] {
        let seen = Set(entries.map { Self.key($0.file) }), open = Set(open.map(Self.key))
        for (key, note) in notes where !seen.contains(key) && note.saved != nil {
            if note.needsSave { notes[key]?.saved = nil } else if !open.contains(key) { notes[key] = nil }
        }
        unread = [:]
        return entries.compactMap { entry in
            let key = Self.key(entry.file)
            guard let known = notes[key] else { unread[key] = entry.file; return entry }
            if known.fileDate == entry.modified || known.needsSave { return nil }
            var entry = entry
            entry.known = known.fileDate
            return entry
        }
    }

    /// Takes in a file's text, unless the note was edited, saved, renamed or removed here since the file was listed.
    public func add(_ entry: Entry, text: String) {
        let key = Self.key(entry.file), known = notes[key]
        guard known.map({ $0.fileDate == entry.known && !$0.needsSave }) ?? (unread[key] != nil) else { return }
        var note = Note(file: entry.file, page: Note.page(from: text, file: entry.file), modified: entry.modified ?? now(), created: entry.created ?? now(), saved: text, fileDate: entry.modified)
        if let known {
            (note.history, note.markdownEnding) = (known.history, known.markdownEnding)
            if known.page != note.page { note.history.record(known.page, before: .command, at: now()) }
        }
        unread[key] = nil
        notes[key] = note
    }

    /// The file a link or title names, when it is in the folder but has not been read yet.
    public func unreadFile(for target: String) -> String? {
        let name = Self.key(Note.clean(target)), digits = target.prefix { $0.isASCII && $0.isNumber }
        return unread.values.first { file in
            let stem = Note.stem(file), id = stem.prefix { $0.isASCII && $0.isNumber }
            let title = id.count == 12 ? stem.dropFirst(12).trimmingCharacters(in: .whitespaces) : stem
            return Self.key(stem) == name || Self.key(title) == name || digits.count == 12 && digits == id
        }
    }

    /// Reads changes other programs made. A folder that cannot be listed changes nothing.
    public func reload(keeping open: Set<String> = []) {
        guard let entries = try? Self.list(folder) else { return }
        let count = notes.count, changed = accept(entries, keeping: open)
        for entry in changed { if let text = read(url(entry.file)) { add(entry, text: text) } }
        if !changed.isEmpty || notes.count != count { otherChanges += 1 }
    }

    private func read(_ url: URL) -> String? { Self.read(url, isShared: isShared) }

    /// Safe on any thread. In a shared folder this may wait for a download.
    public static func read(_ url: URL, isShared: Bool) -> String? {
        guard isShared else { return try? String(contentsOf: url, encoding: .utf8) }
        return try? coordinate { coordinator, error, run in
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { url in run { try String(contentsOf: url, encoding: .utf8) } }
        }
    }

    private func write(_ text: String, to url: URL) throws {
        diskChanges += 1
        try Self.write(text, to: url, isShared: isShared)
    }

    static func write(_ text: String, to url: URL, isShared: Bool) throws {
        guard isShared else { return try write(text, to: url) }
        try coordinate { coordinator, error, run in
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in run { try Self.write(text, to: url) } }
        }
    }

    /// Runs coordinated file work, and throws both the coordinator's error and the work's own.
    private static func coordinate<T>(_ start: (NSFileCoordinator, inout NSError?, (() throws -> T) -> Void) -> Void) throws -> T {
        var error: NSError?
        var result: Result<T, Error>?
        start(NSFileCoordinator(), &error) { work in result = Result { try work() } }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    /// Replaces the file in one step and keeps its creation date and Finder tags.
    private static func write(_ text: String, to url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return try Data(text.utf8).write(to: url, options: .atomic) }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let new = folder.appendingPathComponent(url.lastPathComponent)
        try Data(text.utf8).write(to: new)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: new)
    }

    private static func date(_ url: URL) -> Date? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

/// One row of the `[[` list.
public enum Choice: Equatable {
    case note(file: String, title: String, preview: String)
    case create(title: String)

    init(_ note: Note) { self = .note(file: note.file, title: note.title.isEmpty ? note.stem : note.title, preview: note.preview) }
}
