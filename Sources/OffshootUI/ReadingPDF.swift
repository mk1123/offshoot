import AppKit
import OffshootCore
import OffshootStyle
import PDFKit

/// A PDF whose words can be selected and written about.
final class ReadingPDF: PDFView {
    var onFocus: (() -> Void)?
    /// A letter was typed while words were selected.
    var onType: ((String) -> Void)?
    private var start: (page: PDFPage, point: NSPoint)?

    var words: String? {
        guard let text = currentSelection?.string, !text.allSatisfy(\.isWhitespace) else { return nil }
        // Every line of a page ends with a line break, which is no part of what it says.
        return text.replacingOccurrences(of: #"(?<=\w)-\n(?=[a-z])"#, with: "", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func place(_ event: NSEvent) -> (page: PDFPage, point: NSPoint)? {
        let at = convert(event.locationInWindow, from: nil)
        return page(for: at, nearest: true).map { ($0, convert(at, to: $0)) }
    }

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).map { $0 is NSScroller ? $0 : self } }
    override func becomeFirstResponder() -> Bool { onFocus?(); return true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        clearSelection()
        start = place(event)
        if event.clickCount == 2, let start { setCurrentSelection(start.page.selectionForWord(at: start.point), animate: false) }
        if event.clickCount == 3, let start { setCurrentSelection(start.page.selectionForLine(at: start.point), animate: false) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let end = place(event) else { return }
        documentView?.autoscroll(with: event)
        setCurrentSelection(document?.selection(from: start.page, at: start.point, to: end.page, at: end.point), animate: false)
    }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        guard words == nil, let start, let link = start.page.annotation(at: start.point) else { return }
        if let action = link.action { perform(action) } else if let destination = link.destination { go(to: destination) }
    }

    override func keyDown(with event: NSEvent) {
        if words != nil, let typed = Typed.letters(event) { onType?(typed) } else { super.keyDown(with: event) }
    }

    // MARK: Passages

    /// The text of each page without spaces, with where every character is.
    private lazy var pages: [(page: PDFPage, text: String)] = (0..<(document?.pageCount ?? 0)).compactMap { document?.page(at: $0) }.map { ($0, $0.string ?? "") }

    func find(_ quote: String) -> PDFSelection? {
        for (page, text) in pages { if let range = Locating.range(of: quote, in: text) { return page.selection(for: range) } }
        // A passage may go on over the end of a page.
        for (one, two) in zip(pages, pages.dropFirst()) {
            let first = (one.text as NSString).length
            guard let range = Locating.range(of: quote, in: one.text + "\n" + two.text), range.location < first, let start = one.page.selection(for: NSRange(location: range.location, length: first - range.location)) else { continue }
            if NSMaxRange(range) > first + 1, let rest = two.page.selection(for: NSRange(location: 0, length: NSMaxRange(range) - first - 1)) { start.add(rest) }
            return start
        }
        return nil
    }

    func mark(_ quotes: [String]) {
        let found = quotes.compactMap(find)
        found.forEach { $0.color = NSColor(red: 1, green: 0.83, blue: 0.24, alpha: 0.45) }
        highlightedSelections = found.isEmpty ? nil : found
    }

    func go(toQuote quote: String) -> Bool {
        guard let found = find(quote), let page = found.pages.first else { return false }
        let box = found.bounds(for: page), room = convert(NSRect(x: 0, y: 0, width: 1, height: bounds.height / 3), to: page).height
        go(to: PDFDestination(page: page, at: NSPoint(x: box.minX, y: box.maxY + abs(room))))
        return true
    }
}

enum Typed {
    /// The letters a key types. Nil for keys that do something else, and for a space, which scrolls.
    static func letters(_ event: NSEvent, allowsSpace: Bool = false) -> String? {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty, let text = event.characters, let first = text.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(first), !(0xF700...0xF8FF).contains(first.value), allowsSpace || !text.allSatisfy(\.isWhitespace) else { return nil }
        return text
    }
}
