import Foundation

/// Undo and redo for one note. Each step is the whole page, so text, versions, ghosts and overflow are undone together.
struct History {
    /// What an edit was, so that a run of typing or deleting is undone in one step.
    enum Edit {
        case typing(part: Part, range: NSRange, length: Int, isNewLine: Bool)
        case command
        /// Everything done while the list of versions is open once is one step.
        case session(Int)
    }

    private(set) var past: [Page] = []
    private(set) var future: [Page] = []
    private var last: (part: Part, end: Int, isDeleting: Bool, date: Date)?
    private(set) var session: Int?
    private static let pause: TimeInterval = 3
    private static let limit = 500

    mutating func record(_ page: Page, before edit: Edit, at date: Date) {
        future = []
        var continues = false
        var next: (part: Part, end: Int, isDeleting: Bool, date: Date)?
        if case .typing(let part, let range, let length, let isNewLine) = edit {
            let isDeleting = length == 0
            if let last, last.part == part, last.isDeleting == isDeleting, date.timeIntervalSince(last.date) < Self.pause {
                continues = isDeleting ? NSMaxRange(range) == last.end : range.length == 0 && range.location == last.end
            }
            if !isNewLine { next = (part, isDeleting ? range.location : range.location + length, isDeleting, date) }
        }
        last = next
        if case .session(let id) = edit {
            continues = session == id
            session = id
        } else { session = nil }
        guard !continues else { return }
        past.append(page)
        if past.count > Self.limit { past.removeFirst() }
    }

    /// What is typed next at this place belongs to the step just made.
    mutating func goOn(at end: Int, in part: Part, date: Date) { last = (part, end, false, date) }

    mutating func undo(from page: Page) -> Page? {
        guard let previous = past.popLast() else { return nil }
        future.append(page)
        last = nil
        session = nil
        return previous
    }

    mutating func redo(from page: Page) -> Page? {
        guard let next = future.popLast() else { return nil }
        past.append(page)
        last = nil
        session = nil
        return next
    }

    /// Forgets the step a session made, and returns the page as it was before.
    mutating func cancel(_ id: Int) -> Page? {
        guard session == id else { return nil }
        session = nil
        return past.popLast()
    }

    mutating func end(_ id: Int, at page: Page) {
        guard session == id else { return }
        session = nil
        if past.last == page { past.removeLast() }
    }

    /// Changes every remembered page, so that undo does not bring back links to a note's old title.
    mutating func update(_ change: (inout Page) -> Void) {
        for index in past.indices { change(&past[index]) }
        for index in future.indices { change(&future[index]) }
    }
}
