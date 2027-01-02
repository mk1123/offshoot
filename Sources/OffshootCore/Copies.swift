import Foundation

/// Older copies of notes, in a hidden folder beside them: one from before the first change, and one for each entry in a change log. None is ever removed.
/// They are kept under the note's file name, because the date a file was made differs between devices.
public struct Copies {
    let folder: URL
    /// Another app syncs the folder, so files are read and written through the system's file coordination, which may wait for a download.
    private let isShared: Bool
    init(folder: URL, isShared: Bool = false) { (self.folder, self.isShared) = (folder.appendingPathComponent(".changelog", isDirectory: true), isShared) }

    /// Whether this device has the folder. The Mac makes it.
    public var isHere: Bool { FileManager.default.fileExists(atPath: folder.path) }

    /// Dropbox takes spaces off the end of a folder's name, so they are left out from the start.
    static func name(_ stem: String) -> String { stem.trimmingCharacters(in: .whitespaces) }
    private func place(_ stem: String) -> URL { folder.appendingPathComponent(Self.name(stem), isDirectory: true) }

    /// A note's copies, oldest first.
    func all(_ stem: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: place(stem), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { NoteStore.read($0, isShared: isShared) }
    }

    /// Safe on any thread. The text to compare a note with. An entry that was undone does not count: the change log is then as it was before that entry.
    public func latest(_ stem: String, for text: String) -> String? {
        func log(_ text: String) -> String { ChangeLog.section(in: text).map { (text as NSString).substring(with: $0.whole).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "" }
        var copies = all(stem)
        while copies.count > 1, log(copies[copies.count - 2]) == log(text), log(copies[copies.count - 1]) != log(text) { copies.removeLast() }
        return copies.last
    }

    func add(_ text: String, of stem: String, at date: Date) throws {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"), "yyyy-MM-dd HHmmss.SSS")
        try FileManager.default.createDirectory(at: place(stem), withIntermediateDirectories: true)
        try NoteStore.write(text, to: place(stem).appendingPathComponent(format.string(from: date) + ".txt"), isShared: isShared)
    }

    func rename(_ stem: String, to new: String) {
        let files = FileManager.default
        guard files.fileExists(atPath: place(stem).path) else { return }
        if files.fileExists(atPath: place(new).path), Self.name(stem).lowercased() != Self.name(new).lowercased() { // left by a note that is gone
            try? files.moveItem(at: place(new), to: place(new + " (earlier note \(UUID().uuidString.prefix(4)))"))
        }
        try? files.moveItem(at: place(stem), to: place(new))
    }
}

extension NoteStore {
    /// Keeps a first copy of every note that has none. The first time, that is every note; later, a note once it was left alone for a week, so that writing it is not a change.
    public func keepFirstCopies(now: Date = Date()) throws {
        let isFirst = !FileManager.default.fileExists(atPath: copies.folder.path)
        let kept = Set(((try? FileManager.default.contentsOfDirectory(atPath: copies.folder.path)) ?? []).map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        for note in find("", order: .created) where !kept.contains(Copies.name(note.stem).precomposedStringWithCanonicalMapping.lowercased()) && (isFirst || now.timeIntervalSince(note.modified) > 7 * 86_400) {
            try copies.add(note.text, of: note.stem, at: now)
        }
    }

    /// What changed in a note since its last entry, or nil when it has no older copy.
    public func changes(in file: String) -> ChangeLog.Changes? {
        guard let note = note(file), let old = copies.latest(note.stem, for: note.text) else { return nil }
        return ChangeLog.changes(from: old, to: note.text)
    }

    /// The lines of an entry, and what to tell the writer about them, if anything. Claude words only passages that were rewritten, and never sees a private note.
    public func entry(for changes: ChangeLog.Changes, in file: String, asker: Asker) async throws -> (lines: [String], message: String?) {
        guard changes.needsWords else { return (changes.lines, nil) }
        let plain = changes.lines + ChangeLog.plainLines(changes)
        guard note(file)?.isPrivate == false else { return (plain, nil) }
        do {
            guard let lines = try await asker.describe(changes, examples: examples(except: file)) else { return (plain, nil) }
            let all = changes.lines + lines
            return (all, all.isEmpty ? "Only the wording changed, so nothing was added" : nil)
        } catch let problem as Asker.Failure { return (plain, problem == .noKey ? "Added without Claude, which needs your API key" : "Added without Claude. " + problem.localizedDescription) }
    }

    /// Adds an entry to a note's change log and keeps a copy of the note for the next one. `text` is the note as it was compared: what was typed since then belongs to the next entry. Returns the note's file name and where the entry is.
    public func log(_ lines: [String], in file: String, comparedWith text: String, now: Date = Date()) throws -> (file: String, entry: NSRange) {
        guard let note = note(file) else { return (file, NSRange(location: 0, length: 0)) }
        let day = now.formatted(.dateTime.month(.abbreviated).day().year().locale(Locale(identifier: "en_US")))
        func adding(to text: String) -> String { let edit = ChangeLog.adding(lines, on: day, to: text); return (text as NSString).replacingCharacters(in: edit.range, with: edit.text) }
        let edit = ChangeLog.adding(lines, on: day, to: note.text)
        try copies.add(adding(to: text), of: note.stem, at: now)
        let spaces = edit.text.reversed().prefix { $0.isWhitespace }.count
        return (try change(file) { $0.body.replace(edit.range, with: edit.text) }, NSRange(location: edit.range.location, length: (edit.text as NSString).length - spaces))
    }

    /// Text that shows how the writer writes: the start of the notes changed last, except this one and private ones.
    public func examples(except file: String) -> [String] {
        find("", order: .modified).lazy.filter { $0.file != file && !$0.isPrivate }.map { ChangeLog.subject(of: $0.text) }.filter { $0.count > 300 }.prefix(3).map { String($0.prefix(900)) }
    }
}
