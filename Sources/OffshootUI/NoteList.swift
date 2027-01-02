import AppKit
import OffshootStyle
import OffshootCore

/// The notes that match the search. It never takes the keyboard: keys come from the search field or the menu.
final class NoteList: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onClick: ((Note, _ beside: Bool) -> Void)?
    /// Asked for what a right-click on these notes offers.
    var onMenu: ((_ files: [String]) -> [NSMenuItem])?
    /// Called when a heading that can be folded is clicked.
    var onFold: ((String) -> Void)?
    /// The files of the notes on the website.
    var published: Set<String> = []
    private(set) var notes: [Note] = []
    private enum Row { case heading(String, count: Int, isFolded: Bool?), note(Int) }
    /// The number of notes, with those under folded headings.
    private(set) var total = 0
    private var rows: [Row] = []
    /// The row of each note.
    private var places: [Int] = []

    private let scroll = NSScrollView()
    private let table = Table()

    override init(frame: NSRect) {
        super.init(frame: frame)
        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.rowHeight = Theme.rowHeight
        table.intercellSpacing = .zero
        table.style = .plain
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.allowsMultipleSelection = true // Shift-click, to move several notes
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.menu = NSMenu()
        table.fill = { [weak self] in self?.fill($0, row: $1) }
        table.mark = { [weak self] row in guard let self, let index = self.note(at: row) else { return false }; return self.onMark?(self.notes[index].file) ?? false }
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.top = 7
        scroll.contentInsets.bottom = 7
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let isNew = table.tableColumns[0].width != bounds.width
        table.tableColumns[0].width = bounds.width
        if isNew, !answers.isEmpty { table.noteHeightOfRows(withIndexesChanged: IndexSet(rows.indices)) }
    }

    /// Notes that a new note will link to.
    var marked: [String] = [] { didSet { if marked != oldValue { for row in rows.indices { (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NoteRow)?.isMarked = note(at: row).map { marked.contains(notes[$0].file) } ?? false } } } }
    /// Option-click on a note, while it marks notes. Returns false when it selects them instead.
    var onMark: ((String) -> Bool)?

    /// Sentences shown in full below the names of their notes. Set before the notes are.
    var answers: [String: Question.Answer] = [:]

    /// `folded` names the headings whose notes are hidden. Without it, headings cannot be folded.
    func show(_ groups: [Related.Group], folded: Set<String>? = nil) {
        (notes, rows, places) = ([], [], [])
        total = groups.reduce(0) { $0 + $1.notes.count }
        for group in groups {
            if let title = group.title {
                let isFolded = folded?.contains(title)
                rows.append(.heading(title, count: group.notes.count, isFolded: isFolded))
                if isFolded == true { continue }
            }
            for note in group.notes {
                places.append(rows.count)
                rows.append(.note(notes.count))
                notes.append(note)
            }
        }
        table.reloadData()
    }

    /// Shows more results without moving what is on screen.
    func update(_ groups: [Related.Group], folded: Set<String>? = nil) {
        let files = selectedFiles, top = top
        show(groups, folded: folded)
        select(files)
        self.top = top
    }

    /// How far down the list is scrolled.
    var top: NSPoint {
        get { scroll.contentView.bounds.origin }
        set { table.layoutSubtreeIfNeeded(); scroll.contentView.scroll(to: newValue); scroll.reflectScrolledClipView(scroll.contentView) }
    }

    var headings: [String] { rows.compactMap { if case .heading(let title, _, _) = $0 { return title } else { return nil } } }

    private func note(at row: Int) -> Int? {
        guard rows.indices.contains(row), case .note(let index) = rows[row] else { return nil }
        return index
    }

    /// Counted in notes, without the headings.
    var selectedRow: Int? { note(at: table.selectedRow) }

    /// The notes selected, more than one after a Shift-click.
    var selectedFiles: [String] { table.selectedRowIndexes.compactMap(note(at:)).map { notes[$0].file } }

    /// Selects those of the notes that are listed.
    func select(_ files: [String]) {
        let wanted = Set(files)
        table.selectRowIndexes(IndexSet(notes.indices.filter { wanted.contains(notes[$0].file) }.map { places[$0] }), byExtendingSelection: false)
    }

    func select(_ file: String?, scrolls: Bool = true) { select(row: file.flatMap { file in notes.firstIndex { $0.file == file } }, scrolls: scrolls) }

    func select(row: Int?, scrolls: Bool = true) {
        guard let row, notes.indices.contains(row) else { return table.deselectAll(nil) }
        table.selectRowIndexes([places[row]], byExtendingSelection: false)
        guard scrolls else { return }
        if places[row] > 0 { table.scrollRowToVisible(places[row] - 1) } // with the heading above it
        table.scrollRowToVisible(places[row])
    }

    /// Without items, as on a heading, no menu opens.
    private func fill(_ menu: NSMenu, row: Int) {
        menu.removeAllItems()
        guard let row = note(at: row) else { return }
        let file = notes[row].file, selected = selectedFiles
        onMenu?(selected.count > 1 && selected.contains(file) ? selected : [file]).forEach(menu.addItem)
    }

    @objc private func clicked() {
        guard let row = note(at: table.clickedRow), NSApp.currentEvent?.modifierFlags.isDisjoint(with: [.shift, .option]) != false else { return }
        onClick?(notes[row], NSApp.currentEvent?.modifierFlags.contains(.command) ?? false)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let index = note(at: row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(notes[index].file, forType: PlaceBar.dragged)
        return item
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let index = note(at: row) else { return 34 }
        return answers[notes[index].file].map { Theme.rowHeight + NoteRow.height(of: $0.words, width: bounds.width) } ?? Theme.rowHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { note(at: row) != nil }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        if case .heading(let title, let count, let isFolded) = rows[row] {
            let heading = HeadingRow()
            (heading.title, heading.count, heading.isFolded) = (title, count, isFolded)
            heading.onPress = { [weak self] in self?.onFold?(title) }
            return heading
        }
        let id = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? NoteRow ?? NoteRow()
        view.identifier = id
        view.note = note(at: row).map { notes[$0] }
        view.answer = view.note.flatMap { answers[$0.file]?.words }
        view.isMarked = view.note.map { marked.contains($0.file) } ?? false
        view.isPublished = view.note.map { published.contains($0.file) } ?? false
        return view
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SelectionRow() }
}

/// Fills its menu for the row under the pointer.
private final class Table: NSTableView {
    var fill: ((NSMenu, _ row: Int) -> Void)?
    var mark: ((_ row: Int) -> Bool)?
    /// Option-click adds a row to the selection or takes it out. Command-click opens a note beside.
    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard event.modifierFlags.intersection([.option, .shift, .command]) == .option, row >= 0, delegate?.tableView?(self, shouldSelectRow: row) == true else { return super.mouseDown(with: event) }
        if mark?(row) == true { return }
        if selectedRowIndexes.contains(row) { deselectRow(row) } else { selectRowIndexes([row], byExtendingSelection: true) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu else { return nil }
        fill?(menu, row(at: convert(event.locationInWindow, from: nil)))
        return menu.items.isEmpty ? nil : super.menu(for: event)
    }
}

final class ActionItem: NSMenuItem {
    private let work: () -> Void
    init(_ title: String, _ work: @escaping () -> Void) {
        self.work = work
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc func run() { work() }
}

private final class SelectionRow: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.selectedRow.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 7, yRadius: 7).fill()
    }
}

private final class HeadingRow: NSView {
    var title = "", count = 0
    var isFolded: Bool?
    var onPress: (() -> Void)?
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { if isFolded == nil { super.mouseDown(with: event) } else { onPress?() } }
    override func accessibilityPerformPress() -> Bool { onPress?(); return isFolded != nil }
    override func draw(_ dirtyRect: NSRect) {
        let look: [NSAttributedString.Key: Any] = [.font: Theme.font(12, .medium), .foregroundColor: Theme.secondary]
        (title as NSString).draw(at: NSPoint(x: 20, y: 12), withAttributes: look)
        guard let isFolded else { return }
        let number = "\(count)" as NSString
        number.draw(at: NSPoint(x: bounds.width - 20 - number.size(withAttributes: look).width, y: 12), withAttributes: look)
        guard let arrow = NSImage(systemSymbolName: isFolded ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 7, weight: .semibold).applying(.init(paletteColors: [Theme.secondary]))) else { return }
        arrow.draw(in: NSRect(x: 12 - arrow.size.width / 2, y: 20 - arrow.size.height / 2, width: arrow.size.width, height: arrow.size.height))
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { isFolded == nil ? .staticText : .disclosureTriangle }
    override func accessibilityLabel() -> String? { title }
    override func accessibilityValue() -> Any? { isFolded.map { $0 ? 0 : 1 } ?? title }
}

private final class NoteRow: NSView {
    var note: Note? { didSet { needsDisplay = true } }
    var isPublished = false { didSet { needsDisplay = true } }
    var isMarked = false { didSet { needsDisplay = true } }
    var answer: String? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    private static func words(_ answer: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: answer, attributes: [.font: Theme.font(12), .foregroundColor: Theme.text, .paragraphStyle: paragraph])
    }
    /// Up to five lines.
    static func height(of answer: String, width: CGFloat) -> CGFloat {
        let line = Theme.font(12).boundingRectForFont.height
        return min(ceil(words(answer).boundingRect(with: NSSize(width: width - 40, height: 1000), options: [.usesLineFragmentOrigin]).height), ceil(5 * line)) + 6
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let note else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.allowsDefaultTighteningForTruncation = false // squeezed letters would not line up with the rows around them
        func line(_ text: String, _ font: NSFont, _ color: NSColor, y: CGFloat) {
            (text as NSString).draw(with: NSRect(x: 20, y: y, width: bounds.width - (isMarked ? 56 : 40), height: 20),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        }
        line(note.title.isEmpty ? note.file : note.title, Theme.font(13, .medium), Theme.text, y: 7)
        if let answer { Self.words(answer).draw(with: NSRect(x: 20, y: 45, width: bounds.width - 40, height: bounds.height - 49), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        func mark(_ symbol: String, y: CGFloat) {
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .regular).applying(.init(paletteColors: [Theme.secondary]))) else { return }
            image.draw(in: NSRect(x: bounds.width - 13 - image.size.width / 2, y: y, width: image.size.width, height: image.size.height))
        }
        if isMarked, let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Will be linked")?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [Theme.background, Theme.accent]))) {
            image.draw(in: NSRect(x: bounds.width - 16 - image.size.width / 2, y: (Theme.rowHeight - image.size.height) / 2, width: image.size.width, height: image.size.height))
        }
        if note.isPinned, !isMarked { mark("pin.fill", y: 10) }
        if isPublished, !isMarked { mark("globe", y: note.isPinned ? 27 : 10) }
        let day = note.created
        let date = "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.dropFirst(6).prefix(2))  "
        line(date + (answer == nil ? note.preview : ""), Theme.font(12), Theme.secondary, y: 25)
    }
}
