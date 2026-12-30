import AppKit
import OffshootStyle

/// A box over the window that runs any command by its name. The commands come from the menus, so the two always agree.
final class CommandPalette: NSView, NSTextFieldDelegate {
    struct Command {
        let item: NSMenuItem, menu: String, title: String, keys: String, words: String
        /// Whether it could run when the box opened.
        let isOn: Bool
    }

    /// Called when it should go away, with the command to run. `returnsFocus` is false when the keyboard has moved elsewhere already.
    var onClose: ((_ command: NSMenuItem?, _ returnsFocus: Bool) -> Void)?
    let field = NSTextField()
    let list = ChoiceList()
    private static let most = 12
    private let commands: [Command]
    private var found: [Command] = []
    private let card = CardView(), line = HairlineView()

    /// Made before it takes the keyboard, because some commands depend on what has it.
    init(menu: NSMenu) {
        commands = Self.commands(in: menu)
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
        field.placeholderAttributedString = NSAttributedString(string: "Run a command", attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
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

    private static func commands(in menu: NSMenu) -> [Command] {
        menu.items.compactMap(\.submenu).flatMap { menu in
            menu.items.compactMap { item in
                guard let action = item.action, !item.isHidden, !item.isSeparatorItem, action != #selector(Workspace.showCommands) else { return nil }
                let target = item.target ?? NSApp.target(forAction: action, to: nil, from: item) as AnyObject?
                let isOn = target != nil && (target as? NSMenuItemValidation)?.validateMenuItem(item) != false // this also names the item for what it does now
                return Command(item: item, menu: menu.title, title: item.title.replacingOccurrences(of: "…", with: ""), keys: ShortcutsPanel.keys(of: item), words: CommandWords.of(action), isOn: isOn)
            }
        }
    }

    /// Commands with every word typed, those that can run first: names that start with it, then words that do, then the rest, and last those found by related words.
    static func matching(_ query: String, in commands: [Command]) -> [Command] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased(), words = typed.split(separator: " ").map(String.init)
        func rank(_ command: Command) -> Int? {
            let title = command.title.lowercased(), parts = title.split(separator: " ")
            if title.hasPrefix(typed) { return 0 }
            if words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) { return 1 }
            if words.allSatisfy(title.contains) { return 2 }
            if words.allSatisfy((command.menu.lowercased() + " " + title).contains) { return 3 }
            return words.allSatisfy((command.menu.lowercased() + " " + title + " " + command.words).contains) ? 4 : nil
        }
        return commands.enumerated().compactMap { index, command in rank(command).map { (command.isOn ? 0 : 1, $0, index, command) } }
            .sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.map(\.3)
    }

    private func refresh() {
        found = Array(Self.matching(field.stringValue, in: commands).prefix(Self.most))
        list.show(found.map { .init(title: $0.title, detail: $0.menu, keys: $0.keys, isOff: !$0.isOn) })
        needsLayout = true
    }

    private func accept() {
        guard found.indices.contains(list.index), found[list.index].isOn else { return Beep.play() }
        onClose?(found[list.index].item, true)
    }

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

    /// A command's shortcut closes the box, and the command then runs on what was there before. The box's own shortcut only closes it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isForField else { return false }
        onClose?(nil, true)
        return event.charactersIgnoringModifiers?.lowercased() == "p" && event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.command, .shift]
    }

    /// The keyboard went elsewhere.
    func controlTextDidEndEditing(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in if let self, self.superview != nil, self.field.currentEditor() == nil { self.onClose?(nil, false) } }
    }
}
