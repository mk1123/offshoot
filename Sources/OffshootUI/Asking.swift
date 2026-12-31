import AppKit
import OffshootStyle
import OffshootCore

/// Claude's question, low in the window while the writer goes on writing. It never takes the keyboard.
final class QuestionCard: NSView {
    private let card = CardView(), label = NSTextField(wrappingLabelWithString: ""), hint = NSTextField(labelWithString: "")
    /// What it says, or nothing while it is away.
    var text: String { isHidden ? "" : label.stringValue }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = Theme.font(15)
        label.isSelectable = false
        hint.font = Theme.font(12)
        hint.textColor = Theme.secondary
        [label, hint].forEach(card.addSubview)
        addSubview(card)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func show(_ text: String, isQuestion: Bool, width: CGFloat) {
        label.stringValue = text
        label.textColor = isQuestion ? Theme.text : Theme.secondary
        hint.stringValue = isQuestion ? "esc to close  ·  ⇧⌘A for another" : "esc to close"
        hint.sizeToFit()
        let inner = min(width - 80, 560) - 40
        let height = ceil(label.sizeThatFits(NSSize(width: inner, height: 1000)).height)
        label.frame = NSRect(x: 20, y: 16, width: inner, height: height)
        hint.setFrameOrigin(NSPoint(x: 20, y: 16 + height + 8))
        card.frame = NSRect(x: 40, y: 40, width: inner + 40, height: hint.frame.maxY + 14)
        setFrameSize(NSSize(width: card.frame.width + 80, height: card.frame.height + 80)) // with room for the shadow
        isHidden = false
        superview?.needsLayout = true
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text])
    }

    override func hitTest(_ point: NSPoint) -> NSView? { card.frame.contains(convert(point, from: superview)) ? self : nil }
    override func mouseDown(with event: NSEvent) { isHidden = true }
    override func isAccessibilityElement() -> Bool { !isHidden }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text }
}

extension Workspace {
    /// Asks Claude for one question about the line of the caret, or the selected words.
    @objc public func askQuestion(_ sender: Any?) {
        guard focused.noteState != .hidden, focused.part == .body, let line = Asker.line(at: focused.text.selectedRange(), in: focused.text.string) else { return Beep.play() }
        guard asker.hasKey else { return enterClaudeKey(nil) }
        let file = focused.file, note = focused.text.string
        if asking?.file != file || asking?.line != line { asking = (file, line, []) }
        let asked = asking?.asked ?? []
        questionTask?.cancel()
        questionCard.show("Thinking of a question…", isQuestion: false, width: questionWidth)
        questionTask = Task { @MainActor [weak self, asker] in
            let result: Result<String, Error>
            do { result = .success(try await asker.ask(note: note, line: line, asked: asked)) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled, !self.questionCard.isHidden else { return }
            switch result {
            case .success(let question):
                self.asking?.asked.append(question)
                self.questionCard.show(question, isQuestion: true, width: self.questionWidth)
            case .failure(let error):
                self.questionCard.show(error.localizedDescription, isQuestion: false, width: self.questionWidth)
                if error as? Asker.Failure == .wrongKey { self.closeQuestion(); self.askForKey("Claude didn’t accept that key", .claude, then: { [weak self] _ in self?.askQuestion(nil) }) }
            }
        }
    }

    private var questionWidth: CGFloat { strip.bounds.width }

    /// Returns whether a question was showing.
    @discardableResult
    func closeQuestion() -> Bool {
        questionTask?.cancel()
        guard !questionCard.isHidden else { return false }
        questionCard.isHidden = true
        return true
    }

    @objc public func enterClaudeKey(_ sender: Any?) {
        askForKey("Your Claude API key", .claude, then: sender == nil ? { [weak self] _ in self?.askQuestion(nil) } : nil)
    }

    /// The key for searching by subject and for questions in the search.
    @objc public func enterTypeSafeKey(_ sender: Any?) { askForTypeSafeKey("Your TypeSafe API key") }

    private func askForTypeSafeKey(_ title: String) {
        askForKey(title, .typeSafe) { [weak self] key in
            self?.related.use(key: key)
            self?.refreshList()
            Task { @MainActor [weak self] in if await RelatedSearch.accepts(key) == false { self?.askForTypeSafeKey("TypeSafe didn’t accept that key") } }
        }
    }

    static func keyAlert(_ title: String, _ key: KeyWords) -> (alert: NSAlert, field: NSSecureTextField) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = key.explanation
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = key.placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return (alert, field)
    }

    private func askForKey(_ title: String, _ key: KeyWords, then: ((String) -> Void)?) {
        let (alert, field) = Self.keyAlert(title, key)
        alert.beginSheetModal(for: window) { [weak self] response in
            let typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !typed.isEmpty else { return }
            guard key.saved.save(typed) else { return DispatchQueue.main.async { self?.tell("The key couldn’t be saved", "The Keychain didn’t accept it.") } }
            DispatchQueue.main.async { then?(typed) }
        }
    }
}

/// A key, and what to say when asking for it.
struct KeyWords {
    let saved: SavedKey, placeholder: String, explanation: String
    static let claude = KeyWords(saved: .claude, placeholder: "sk-ant-…",
        explanation: "Offshoot keeps it in this Mac’s Keychain. When you ask for a question, the note you’re in is sent to Claude, and your Anthropic account pays for it. You can make a key at platform.claude.com.")
    static let typeSafe = KeyWords(saved: .typeSafe, placeholder: "API key",
        explanation: "Offshoot keeps it in this Mac’s Keychain. With it, a search also finds notes about a subject, and notes that answer a question. When you search, text from your notes is sent to TypeSafe, except notes tagged #private.")
}
