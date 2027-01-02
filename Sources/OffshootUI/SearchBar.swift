import AppKit
import OffshootStyle

/// The one field that finds and creates notes. The right side says what Return will do.
final class SearchBar: NSView, NSTextFieldDelegate {
    enum Key { case down, up, open, openBeside, edit, escape, mark }
    var onChange: (() -> Void)?
    var onKey: ((Key) -> Void)?

    private let field = NSTextField()
    private let hint = NSTextField(labelWithString: "")
    private let line = HairlineView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
        showPlaceholder()
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        hint.font = Theme.font(12)
        hint.alignment = .right
        hint.lineBreakMode = .byTruncatingTail
        [field, hint, line].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var query: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }
    var isActive: Bool { field.currentEditor() != nil }
    /// Whether the search was started from a web page, and so chooses the note that takes its place.
    var isForPage = false { didSet { if isForPage != oldValue { showPlaceholder() } } }

    private func showPlaceholder() {
        field.placeholderAttributedString = NSAttributedString(string: isForPage ? "Open a note in place of this page" : "Find or create a note", attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
    }

    var hintText: String { hint.stringValue }

    func setHint(_ text: String, isCreate: Bool) {
        hint.stringValue = text
        hint.textColor = isCreate ? Theme.accent : Theme.secondary
    }

    func activate() {
        window?.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = Theme.accent
        editor.selectAll(nil)
    }

    override func layout() {
        super.layout()
        let left: CGFloat = 84 // clears the window's close, minimise and zoom buttons
        let width = floor((bounds.width - left) * 0.6)
        field.frame = NSRect(x: left, y: 19, width: width, height: 20)
        hint.frame = NSRect(x: left + width + 12, y: 20, width: bounds.width - left - width - 32, height: 16)
        line.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
    }

    func controlTextDidChange(_ notification: Notification) { onChange?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown): onKey?(.down)
        case #selector(NSResponder.moveUp): onKey?(.up)
        case #selector(NSResponder.insertNewline): onKey?(.open)
        case #selector(NSResponder.insertTab): onKey?(.edit)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor): onKey?(.mark) // Option-Return
        case #selector(NSResponder.cancelOperation): onKey?(.escape)
        default: return false
        }
        return true
    }
}
