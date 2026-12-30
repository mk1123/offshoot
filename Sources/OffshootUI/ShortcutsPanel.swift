import AppKit
import OffshootStyle

/// Everything the app can do and the keys for it, over the window. The commands come from the menus, so the two always agree.
final class ShortcutsPanel: NSView, NSTextFieldDelegate {
    struct Row: Equatable { let title: String, keys: String; var words = "" }
    struct Section { let title: String; var rows: [Row] }

    /// Called when it should go away. False when the keyboard has moved elsewhere already.
    var onClose: ((_ returnsFocus: Bool) -> Void)?
    let sections: [Section]
    /// The commands that match what is typed.
    private(set) var found: [Section] = []
    let field = NSTextField()
    private let line = HairlineView()
    private let card = CardView()
    private let scroll = NSScrollView()
    private let sheet: ShortcutsSheet

    init(menu: NSMenu, workspace: AnyObject) {
        sections = Self.commands(in: menu, of: workspace) + Self.typed
        sheet = ShortcutsSheet(sections: sections)
        super.init(frame: .zero)
        scroll.documentView = sheet
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
        field.placeholderAttributedString = NSAttributedString(string: "Search the shortcuts", attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        found = sections
        [scroll, field, line].forEach(card.addSubview)
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func activate() {
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = Theme.accent
    }

    func controlTextDidChange(_ notification: Notification) {
        found = Self.matching(field.stringValue, in: sections)
        sheet.show(found)
        needsLayout = true
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Commands with every word typed, in their name, their keys, the name of their menu or related words.
    static func matching(_ query: String, in sections: [Section]) -> [Section] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return sections.compactMap { section in
            let rows = section.rows.filter { row in words.allSatisfy { "\(section.title) \(row.title) \(row.keys) \(row.words)".localizedCaseInsensitiveContains($0) } }
            return rows.isEmpty ? nil : Section(title: section.title, rows: rows)
        }
    }

    /// What works while typing, which no menu shows.
    private static let typed = [
        Section(title: "In a note", rows: [
            Row(title: "Link to a note", keys: "[["), Row(title: "Tag", keys: "#word"), Row(title: "Open a link", keys: "click"),
            Row(title: "Open a note beside", keys: "⌘ click"), Row(title: "Add a picture", keys: "⌘V or drag"), Row(title: "What is behind a thought", keys: "click its number"),
        ]),
        Section(title: "In an article or PDF", rows: [Row(title: "Write about it", keys: "select and type"), Row(title: "Write without a passage", keys: "⌘↩")]),
        Section(title: "In linked notes", rows: [Row(title: "Choose thoughts", keys: "click or ↩"), Row(title: "Write what they add up to", keys: "type"), Row(title: "Put them behind a sentence", keys: "click the sentence"), Row(title: "Choose a sentence of yours", keys: "⌥ click")]),
        Section(title: "In the list", rows: [Row(title: "Select several notes", keys: "⇧ click"), Row(title: "Select one more", keys: "⌥ click"), Row(title: "Move them", keys: "drag to a place"), Row(title: "Rename, delete and more", keys: "right-click")]),
        Section(title: "In the search", rows: [
            Row(title: "Choose a note", keys: "↑ ↓"), Row(title: "Open or create", keys: "↩"), Row(title: "Write in the note", keys: "⇥"), Row(title: "Go back", keys: "esc"),
            Row(title: "Exact words", keys: "\"two words\""), Row(title: "Either word", keys: "one OR two"), Row(title: "Without a word", keys: "!word"),
            Row(title: "Links to a note", keys: "[[title]]"), Row(title: "Ask your notes", keys: "a question?"), Row(title: "On the website", keys: "is:published"),
        ]),
    ]

    /// The app's own commands. Those that every Mac app has, such as Copy, are left out.
    private static func commands(in menu: NSMenu, of workspace: AnyObject) -> [Section] {
        menu.items.compactMap(\.submenu).filter { $0 !== NSApp.helpMenu }.map { menu in
            var section = Section(title: menu.title, rows: [])
            for item in menu.items where item.target === workspace || item.action == #selector(NSTextView.performTextFinderAction(_:)) {
                let title = item.title.replacingOccurrences(of: "…", with: "")
                // A second shortcut goes beside the first.
                if let same = section.rows.firstIndex(where: { $0.title == title }) { section.rows[same] = Row(title: title, keys: section.rows[same].keys + "  " + keys(of: item), words: section.rows[same].words) }
                else { section.rows.append(Row(title: title, keys: keys(of: item), words: CommandWords.of(item.action))) }
            }
            return section
        }.filter { !$0.rows.isEmpty }
    }

    static func keys(of item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        let modifiers = item.keyEquivalentModifierMask
        let signs: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let key = ["\r": "↩", "\u{8}": "⌫", "\u{1B}": "esc", "\u{F700}": "↑", "\u{F701}": "↓"][item.keyEquivalent] ?? item.keyEquivalent.uppercased()
        return signs.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 1080)
        let top: CGFloat = 48
        // The card keeps its size while the list gets shorter.
        let full = ShortcutsSheet(sections: sections)
        full.fit(width: width)
        sheet.fit(width: width)
        let height = min(bounds.height - 48, full.frame.height + top)
        card.frame = NSRect(x: round((bounds.width - width) / 2), y: round((bounds.height - height) / 2), width: width, height: height)
        field.frame = NSRect(x: 26, y: 15, width: width - 52, height: 20)
        line.frame = NSRect(x: 0, y: top - 1, width: width, height: 1)
        scroll.frame = NSRect(x: 0, y: top, width: width, height: height - top)
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.withAlphaComponent(0.6).setFill()
        dirtyRect.fill()
    }

    override func mouseDown(with event: NSEvent) { onClose?(true) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown): move(80)
        case #selector(NSResponder.moveUp): move(-80)
        case #selector(NSResponder.cancelOperation), #selector(NSResponder.insertNewline): onClose?(true)
        default: return false
        }
        return true
    }

    private func move(_ distance: CGFloat) {
        let most = max(0, sheet.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, scroll.contentView.bounds.minY + distance), most)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// A command's shortcut closes the panel, and the command then runs on what was there before.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        if event.isForField { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        onClose?(true)
        return ["/", "?"].contains(key) // the panel's own shortcut only closes it
    }

    /// The keyboard went elsewhere.
    func controlTextDidEndEditing(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in if let self, self.superview != nil, self.field.currentEditor() == nil { self.onClose?(false) } }
    }
}

/// The commands, in as many columns as fit.
private final class ShortcutsSheet: NSView {
    private var sections: [ShortcutsPanel.Section]
    private var places: [(x: CGFloat, y: CGFloat)] = []
    private var column: CGFloat = 0
    private static let row: CGFloat = 21, heading: CGFloat = 26, gap: CGFloat = 18, margin: CGFloat = 28, between: CGFloat = 36

    init(sections: [ShortcutsPanel.Section]) {
        self.sections = sections
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    // A click goes to the panel, which closes.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func height(_ section: ShortcutsPanel.Section) -> CGFloat { Self.heading + CGFloat(section.rows.count) * Self.row }

    func show(_ sections: [ShortcutsPanel.Section]) { self.sections = sections }

    /// Fills the columns in order, at the smallest height at which every section has a place.
    func fit(width: CGFloat) {
        let count = max(1, min(3, Int((width - 2 * Self.margin + Self.between) / 290)))
        column = floor((width - 2 * Self.margin - CGFloat(count - 1) * Self.between) / CGFloat(count))
        func arranged(_ limit: CGFloat) -> (places: [(x: CGFloat, y: CGFloat)], columns: Int, height: CGFloat) {
            var places: [(x: CGFloat, y: CGFloat)] = [], index = 0, y: CGFloat = 0, tallest: CGFloat = 0
            for section in sections {
                if y > 0, y + height(section) > limit { (index, y) = (index + 1, 0) }
                places.append((Self.margin + CGFloat(index) * (column + Self.between), 22 + y))
                y += height(section)
                tallest = max(tallest, y)
                y += Self.gap
            }
            return (places, index + 1, tallest)
        }
        var limit = sections.map(height).max() ?? 0
        while arranged(limit).columns > count { limit += Self.row }
        let best = arranged(limit)
        places = best.places
        setFrameSize(NSSize(width: width, height: best.height + 44))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let right = NSMutableParagraphStyle(), left = NSMutableParagraphStyle()
        right.alignment = .right
        left.lineBreakMode = .byTruncatingTail
        left.allowsDefaultTighteningForTruncation = false
        if sections.isEmpty { ("Nothing matches" as NSString).draw(at: NSPoint(x: Self.margin, y: 22), withAttributes: [.font: Theme.font(13), .foregroundColor: Theme.secondary]) }
        for (section, place) in zip(sections, places) {
            (section.title as NSString).draw(at: NSPoint(x: place.x, y: place.y), withAttributes: [.font: Theme.font(12), .foregroundColor: Theme.secondary])
            for (index, row) in section.rows.enumerated() {
                let y = place.y + Self.heading + CGFloat(index) * Self.row
                let keys = NSAttributedString(string: row.keys, attributes: [.font: NSFont.systemFont(ofSize: 13), // its signs for keys are easier to read
                                                                                  .foregroundColor: Theme.secondary, .paragraphStyle: right])
                let taken = ceil(keys.size().width)
                keys.draw(in: NSRect(x: place.x + column - taken - 1, y: y, width: taken + 1, height: Self.row))
                (row.title as NSString).draw(in: NSRect(x: place.x, y: y, width: column - taken - 10, height: Self.row), withAttributes: [.font: Theme.font(13), .foregroundColor: Theme.text, .paragraphStyle: left])
            }
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { sections.map { $0.title + "\n" + $0.rows.map { "\($0.title): \($0.keys)" }.joined(separator: "\n") }.joined(separator: "\n\n") }
}

extension NSEvent {
    /// Whether this is Copy, Paste, Undo or the like, which a text field needs itself.
    var isForField: Bool {
        let key = charactersIgnoringModifiers?.lowercased() ?? ""
        return ["a", "c", "v", "x", "z"].contains(key) && modifierFlags.isDisjoint(with: [.option, .control]) && (!modifierFlags.contains(.shift) || key == "z")
    }
}
