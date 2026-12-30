import AppKit
import OffshootStyle
import OffshootCore

/// Every version of the text chosen in the note, one under the other, and a last row that starts a new one.
/// It is only for choosing: wording is changed in the note, where typing also goes.
final class VersionsList: NSView {
    struct Row: Equatable { var text: String; var author: Author }

    var onSelect: ((Int) -> Void)?
    var onRemove: ((Int) -> Void)?
    var onLevel: ((Int) -> Void)?
    /// Keeps the version selected, or starts a new one from the last row.
    var onAccept: (() -> Void)?
    var onCancel: (() -> Void)?
    /// Text was typed or pasted, which starts a new version. The note gets it.
    var onWrite: ((_ insert: (NoteTextView) -> Void) -> Void)?

    private let scroll = NSScrollView()
    private let content = RowsView()
    private(set) var rows: [Row] = []
    private(set) var selected = 0
    private(set) var levels: [String] = []
    private var level = 0

    private static let header: CGFloat = 34
    private static let edge: CGFloat = 6
    /// Where a row's text starts, from the card's left edge.
    static let textInset: CGFloat = 34
    fileprivate static let rowPadding: CGFloat = 7

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = content
        content.onClick = { [weak self] row in
            guard let self else { return }
            self.onSelect?(row)
            if row == self.rows.count { self.onAccept?() }
        }
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Shows the versions, and returns the height the card needs at this width.
    func show(_ rows: [Row], showing: Int, selected: Int, levels: [String], level: Int, size: CGFloat, width: CGFloat) -> CGFloat {
        (self.rows, self.selected, self.levels, self.level) = (rows, selected, levels, level)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = round(size * 0.3)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: Theme.font(size))
        var y: CGFloat = 0
        content.rows = (0...rows.count).map { index in
            let row = index < rows.count ? rows[index] : nil, isAI = row?.author == .ai
            let text = NSAttributedString(string: row?.text ?? "New version", attributes: [
                .font: Theme.font(size), .paragraphStyle: paragraph, .foregroundColor: row == nil ? Theme.accent : index == selected ? Theme.text : Theme.secondary,
            ])
            let textWidth = width - Self.textInset - (isAI ? 44 : 18)
            let height = max(lineHeight, ceil(text.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height))
            defer { y += height + 2 * Self.rowPadding }
            return .init(frame: NSRect(x: Self.edge, y: y, width: width - 2 * Self.edge, height: height + 2 * Self.rowPadding), text: text,
                         place: NSRect(x: Self.textInset, y: y + Self.rowPadding, width: textWidth, height: height),
                         isSelected: index == selected, isShowing: index == showing, isAI: isAI, isNew: row == nil)
        }
        content.lineHeight = lineHeight
        content.setFrameSize(NSSize(width: width, height: y))
        content.needsDisplay = true
        needsDisplay = true
        return Self.header + y + Self.edge
    }

    override func layout() {
        super.layout()
        scroll.frame = NSRect(x: 0, y: Self.header, width: bounds.width, height: max(0, bounds.height - Self.header - Self.edge))
        if content.rows.indices.contains(selected) { content.scrollToVisible(content.rows[selected].frame) }
    }

    // MARK: Header

    private func label(_ index: Int) -> (NSAttributedString, NSRect) {
        var x: CGFloat = 18
        for (offset, title) in levels.enumerated() {
            let string = NSAttributedString(string: title, attributes: [.font: Theme.font(11, .medium), .foregroundColor: offset == level ? Theme.accent : Theme.secondary])
            let size = string.size()
            if offset == index { return (string, NSRect(x: x, y: round((Self.header - size.height) / 2), width: ceil(size.width), height: ceil(size.height))) }
            x += ceil(size.width) + 14
        }
        return (NSAttributedString(), .zero)
    }

    override func draw(_ dirtyRect: NSRect) {
        for index in levels.indices {
            let (string, rect) = label(index)
            string.draw(at: rect.origin)
        }
        guard levels.count > 1 else { return }
        let hint = NSAttributedString(string: "⌘E", attributes: [.font: Theme.font(11), .foregroundColor: Theme.faint])
        let size = hint.size()
        hint.draw(at: NSPoint(x: bounds.width - 18 - ceil(size.width), y: round((Self.header - size.height) / 2)))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = levels.indices.first(where: { label($0).1.insetBy(dx: -7, dy: -8).contains(point) }) { onLevel?(index) }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.isText { onWrite? { $0.keyDown(with: event) } } else { interpretKeyEvents([event]) }
    }

    @objc func paste(_ sender: Any?) { onWrite? { $0.paste(sender) } }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(NSResponder.moveUp), #selector(NSResponder.insertBacktab): onSelect?(selected - 1)
        case #selector(NSResponder.moveDown), #selector(NSResponder.insertTab): onSelect?(selected + 1)
        case #selector(NSResponder.insertNewline): onAccept?()
        case #selector(NSResponder.deleteBackward), #selector(NSResponder.deleteForward): onRemove?(selected)
        case #selector(NSResponder.cancelOperation): onCancel?()
        default: break
        }
    }
}

private final class RowsView: NSView {
    struct Row { var frame: NSRect; var text: NSAttributedString; var place: NSRect; var isSelected: Bool; var isShowing: Bool; var isAI: Bool; var isNew: Bool }
    var rows: [Row] = []
    var lineHeight: CGFloat = 0
    var onClick: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        for row in rows {
            if row.isSelected {
                Theme.selectedRow.setFill()
                NSBezierPath(roundedRect: row.frame, xRadius: 7, yRadius: 7).fill()
            }
            row.text.draw(with: row.place, options: [.usesLineFragmentOrigin, .usesFontLeading])
            let centre = NSPoint(x: row.frame.minX + 14, y: row.frame.minY + VersionsList.rowPadding + round(lineHeight / 2))
            if row.isNew {
                Theme.accent.setFill()
                NSRect(x: centre.x - 3.5, y: centre.y - 0.5, width: 7, height: 1).fill()
                NSRect(x: centre.x - 0.5, y: centre.y - 3.5, width: 1, height: 7).fill()
            } else { VersionDot.draw(at: centre, radius: row.isShowing ? 3 : 2, isShowing: row.isShowing, isAI: row.isAI) }
            if row.isAI {
                let label = NSAttributedString(string: "AI", attributes: [.font: Theme.font(10, .medium), .foregroundColor: Theme.secondary])
                label.draw(at: NSPoint(x: row.frame.maxX - 26, y: centre.y - round(label.size().height / 2)))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let row = rows.firstIndex(where: { $0.frame.contains(point) }) { onClick?(row) }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// One dot per version: filled for the one showing, square for one an AI wrote.
enum VersionDot {
    static func draw(at centre: NSPoint, radius: CGFloat, isShowing: Bool, isAI: Bool) {
        (isShowing ? Theme.accent : Theme.dot).setFill()
        let rect = NSRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius)
        (isAI ? NSBezierPath(rect: rect) : NSBezierPath(ovalIn: rect)).fill()
    }
}

private extension NSEvent {
    /// Whether the key writes something, as opposed to an arrow, Return, Delete or a shortcut. An accent that waits for its letter has no characters yet.
    var isText: Bool {
        guard modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        guard let first = (characters?.isEmpty == false ? characters : charactersIgnoringModifiers)?.unicodeScalars.first else { return false }
        return first.value >= 32 && first.value != 127 && !(0xF700...0xF8FF).contains(first.value)
    }
}
