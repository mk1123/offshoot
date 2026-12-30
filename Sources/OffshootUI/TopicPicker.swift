import AppKit
import OffshootStyle
import OffshootCore

/// A box over the window that chooses the topic of a note, or renames a topic in every note.
final class TopicPicker: NSView, NSTextFieldDelegate {
    enum Task: Equatable { case choose(current: String?, count: Int = 1), pick, rename(String) }
    enum Answer: Equatable { case topic(String?), rename(String, to: String) }

    /// Called when it should go away, with what was chosen. `returnsFocus` is false when the keyboard has moved elsewhere already.
    var onClose: ((_ answer: Answer?, _ returnsFocus: Bool) -> Void)?
    let field = NSTextField()
    private let topics: [(name: String, count: Int)]
    private(set) var task: Task
    private var answers: [Answer] = []
    private let card = CardView(), line = HairlineView()
    let list = ChoiceList()

    init(_ task: Task, topics: [(name: String, count: Int)]) {
        // A topic Manan started with can be chosen before any note has it.
        let used = Set(topics.map(\.name)), started = Topic.started.map(\.name)
        self.topics = task == .pick ? topics : started.map { name in (name, topics.first { $0.name == name }?.count ?? 0) } + topics.filter { used.contains($0.name) && !started.contains($0.name) }
        self.task = task
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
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

    private func refresh() {
        let typed = field.stringValue.trimmingCharacters(in: .whitespaces), name = Topic.clean(typed)
        var rows: [(ChoiceList.Row, Answer)] = []
        let prompt: String
        switch task {
        case .choose(let current, let count):
            prompt = count > 1 ? "Topic of \(count) notes" : "Topic of this note"
            rows = Topic.choices(typed: typed, current: current, topics: topics).map { (.init(title: $0.title, detail: $0.detail, isNew: $0.isNew), .topic($0.name)) }
        case .pick:
            prompt = "Rename which topic?"
            for topic in topics where typed.isEmpty || topic.name.contains(name ?? typed) { rows.append((.init(title: topic.name, detail: Topic.notes(topic.count)), .topic(topic.name))) }
        case .rename(let old):
            prompt = "New name for \(old)"
            let count = topics.first { $0.name == old }?.count ?? 0
            if let name, name != old {
                let other = topics.first { $0.name == name && $0.count > 0 }
                rows.append((.init(title: other == nil ? "Rename to “\(name)”" : "Merge into “\(name)”", detail: "changes \(Topic.notes(count))", isNew: true), .rename(old, to: name)))
            }
        }
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
        answers = rows.map(\.1)
        list.show(rows.map(\.0))
        needsLayout = true
    }

    private func accept() {
        guard answers.indices.contains(list.index) else { return Beep.play() }
        guard task == .pick, case .topic(let name?) = answers[list.index] else { onClose?(answers[list.index], true); return }
        task = .rename(name)
        field.stringValue = ""
        refresh()
        activate()
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 440), top: CGFloat = 48
        card.frame = NSRect(x: round((bounds.width - width) / 2), y: round(min(120, bounds.height / 6)), width: width, height: top + list.height)
        field.frame = NSRect(x: 18, y: 15, width: width - 36, height: 20)
        line.frame = NSRect(x: 0, y: top - 1, width: width, height: 1)
        line.isHidden = answers.isEmpty
        list.frame = NSRect(x: 0, y: top, width: width, height: list.height)
    }

    override func mouseDown(with event: NSEvent) { onClose?(nil, true) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown): list.move(by: 1)
        case #selector(NSResponder.moveUp): list.move(by: -1)
        case #selector(NSResponder.insertNewline), #selector(NSResponder.insertTab): accept()
        case #selector(NSResponder.cancelOperation): onClose?(nil, true)
        default: return false
        }
        return true
    }

    /// Another command's shortcut closes the box, and the command then runs on what was there before.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isForField else { return false }
        onClose?(nil, true)
        return false
    }

    /// The keyboard went elsewhere.
    func controlTextDidEndEditing(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in if let self, self.superview != nil, self.field.currentEditor() == nil { self.onClose?(nil, false) } }
    }
}
