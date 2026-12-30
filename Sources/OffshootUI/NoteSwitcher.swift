import AppKit
import OffshootStyle

/// A box over the window that goes to a note: one visited lately, or one found by typing.
/// It stays open after Command is let go, unless P was pressed again while Command was held. Then letting go opens the note selected.
final class NoteSwitcher: NSView, NSTextFieldDelegate {
    typealias Choice = (file: String, row: ChoiceList.Row)

    /// Called when it should go away, with the file to open. `returnsFocus` is false when the keyboard has moved elsewhere already.
    var onClose: ((_ file: String?, _ returnsFocus: Bool) -> Void)?
    let field = NSTextField()
    let list = ChoiceList()
    private let card = CardView(), line = HairlineView()
    private let recent: [Choice], first: Int, search: (String) -> [Choice]
    private var found: [Choice] = []
    /// Whether Command has been down since it opened, and whether the selection was moved in that time.
    private var isHeld: Bool, hasStepped = false

    /// `first` is the recent note selected at the start.
    init(recent: [Choice], first: Int, isHeld: Bool, search: @escaping (String) -> [Choice]) {
        (self.recent, self.first, self.isHeld, self.search) = (recent, first, isHeld, search)
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
        field.placeholderAttributedString = NSAttributedString(string: "Go to a note", attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        list.onAccept = { [weak self] in self?.accept() }
        [field, line, list].forEach(card.addSubview)
        addSubview(card)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func activate() {
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = Theme.accent
    }

    func step(_ offset: Int) {
        hasStepped = true
        list.move(by: offset)
    }

    private func refresh() {
        let isEmpty = field.stringValue.allSatisfy(\.isWhitespace)
        found = isEmpty ? recent : search(field.stringValue)
        list.show(found.map(\.row))
        if isEmpty { list.move(by: first) }
        needsLayout = true
    }

    private func accept() {
        guard found.indices.contains(list.index) else { return Beep.play() }
        onClose?(found[list.index].file, true)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil) // only this one: the field tells its delegate of typing the same way
        if let window { NotificationCenter.default.addObserver(self, selector: #selector(windowLeft), name: NSWindow.didResignKeyNotification, object: window) }
    }

    /// Another app came to the front, which then gets the release of Command.
    @objc private func windowLeft() { isHeld = false }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 520), top: CGFloat = 48
        card.frame = NSRect(x: round((bounds.width - width) / 2), y: round(min(120, bounds.height / 6)), width: width, height: top + list.height)
        field.frame = NSRect(x: 18, y: 15, width: width - 36, height: 20)
        line.frame = NSRect(x: 0, y: top - 1, width: width, height: 1)
        line.isHidden = found.isEmpty
        list.frame = NSRect(x: 0, y: top, width: width, height: list.height)
    }

    override func mouseDown(with event: NSEvent) { onClose?(nil, true) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func flagsChanged(with event: NSEvent) {
        guard isHeld, !event.modifierFlags.contains(.command) else { return }
        isHeld = false
        if hasStepped { accept() }
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown): step(1)
        case #selector(NSResponder.moveUp): step(-1)
        case #selector(NSResponder.insertNewline), #selector(NSResponder.insertTab): accept()
        case #selector(NSResponder.cancelOperation): onClose?(nil, true)
        default: return false
        }
        return true
    }

    /// P steps through the notes. Another command's shortcut closes the box, and the command then runs.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.modifierFlags.isDisjoint(with: [.command, .option]), !event.isForField else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch event.keyCode {
        case 53: onClose?(nil, true)
        case 36, 76: accept()
        case 125: step(1)
        case 126: step(-1)
        case 123, 124: return false // these move the caret in the field
        case 51 where !modifiers.contains(.shift): return false // and this deletes a word or the line
        default:
            let isP = event.charactersIgnoringModifiers?.lowercased() == "p"
            if isP, modifiers == .command { step(1) } else if isP, isHeld, modifiers == [.command, .shift] { step(-1) } else {
                onClose?(nil, true)
                return false
            }
        }
        return true
    }

    /// The keyboard went elsewhere.
    func controlTextDidEndEditing(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in if let self, self.superview != nil, self.field.currentEditor() == nil { self.onClose?(nil, false) } }
    }
}
