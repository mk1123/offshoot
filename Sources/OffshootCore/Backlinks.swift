import Foundation

public enum Backlinks {
    /// What a note says above its text, on the Mac and the iPhone.
    public static func label(_ count: Int) -> String { count == 0 ? "" : count == 1 ? "1 note links here" : "\(count) notes link here" }
}

extension NoteStore {
    /// The notes that link to a note.
    public func backlinks(to file: String) -> [Note] {
        guard let target = note(file), !target.isEmptyDraft else { return [] }
        return find("[[\(linkTarget(for: target))]]", order: .created).filter { $0.file != target.file }
    }

    /// Where a text links to a note.
    public func links(to target: Note, in text: String) -> [NSRange] {
        Links.all(in: text).filter { resolve($0.target)?.file == target.file }.map(\.range)
    }
}

// MARK: Links from other apps

extension NoteStore {
    /// A link that opens a note from another app. It holds the note's ID, or else the time its file was made, so renaming the note does not break it.
    /// A note without a file has none.
    public func appLink(for file: String) -> URL? {
        guard let note = note(file), let made = made(note) else { return nil }
        return URL(string: "offshoot://note/" + (note.id ?? made))
    }

    public func note(for link: URL) -> Note? {
        guard link.scheme == "offshoot", link.host() == "note" else { return nil }
        let name = link.lastPathComponent
        if name.count == 12 { return resolve(name) }
        return find("", order: .created).first { $0.id == nil && made($0) == name }
    }

    private func made(_ note: Note) -> String? {
        var url = url(note.file)
        url.removeAllCachedResourceValues()
        guard let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMddHHmmssSSS"
        return format.string(from: date)
    }
}
