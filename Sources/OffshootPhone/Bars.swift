#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit

func glassButton(_ symbol: String, label: String) -> UIButton {
    var look = UIButton.Configuration.glass()
    look.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
    look.baseForegroundColor = Theme.text
    look.cornerStyle = .capsule
    let button = UIButton(configuration: look)
    button.accessibilityLabel = label
    return button
}

/// Back, the list, the title of the note, and a new note.
final class BottomBar: UIView {
    let back = glassButton("chevron.left", label: "Previous note")
    let list = glassButton("list.bullet", label: "All notes")
    let title: UIButton
    let new = glassButton("plus", label: "New note")

    init() {
        var look = UIButton.Configuration.glass()
        look.baseForegroundColor = Theme.text
        look.cornerStyle = .capsule
        look.titleLineBreakMode = .byTruncatingTail
        title = UIButton(configuration: look)
        title.accessibilityIdentifier = "title"
        title.accessibilityHint = "Finds or creates a note. Swipe along it for the previous note."
        super.init(frame: .zero)
        let stack = UIStackView(arrangedSubviews: [back, list, title, new])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            back.widthAnchor.constraint(equalToConstant: 48), list.widthAnchor.constraint(equalToConstant: 48), new.widthAnchor.constraint(equalToConstant: 48),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(title text: String) {
        guard title.configuration?.title != text else { return }
        title.configuration?.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: Theme.font(13, .medium)]))
    }
}

/// Sits above the keyboard, and shows what is slow to type. With text selected it shows what can be done to that text,
/// and while a `[[` link is being typed, notes to link to.
final class KeyBar: UIInputView {
    private weak var owner: PhoneController?
    private let keys = UIStackView()
    private let selection = UIStackView()
    private let choices = UIStackView()
    private let inward = glassButton("increase.indent", label: "Indent"), outward = glassButton("decrease.indent", label: "Outdent"), undo = glassButton("arrow.uturn.backward", label: "Undo")
    private var hasSelection = false
    /// Shown while typing only when the caret is in text that has versions, or is faded.
    private var versionsHere = UIButton(), fadedHere = UIButton()
    private let writing = UIStackView()
    /// Whether a new version is being written, which has its own two buttons.
    var isWriting = false { didSet { if isWriting != oldValue { arrange() } } }
    private let choiceScroll = UIScrollView()

    init(owner: PhoneController) {
        self.owner = owner
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 56), inputViewStyle: .keyboard)
        allowsSelfSizing = false
        func text(_ title: String, _ label: String, _ action: @escaping (PhoneController) -> Void) -> UIButton {
            let button = UIButton(configuration: .glass())
            button.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Theme.font(13, .medium)]))
            button.configuration?.baseForegroundColor = Theme.text
            button.configuration?.contentInsets = .init(top: 8, leading: 12, bottom: 8, trailing: 12)
            button.configuration?.titleLineBreakMode = .byClipping
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.accessibilityLabel = label
            button.addAction(UIAction { [weak owner] _ in if let owner { action(owner) } }, for: .primaryActionTriggered)
            return button
        }
        func hide() -> UIButton {
            let hide = glassButton("keyboard.chevron.compact.down", label: "Hide keyboard")
            hide.addAction(UIAction { [weak owner] _ in owner?.hideKeyboard() }, for: .primaryActionTriggered)
            return hide
        }
        inward.addAction(UIAction { [weak owner] _ in owner?.indent(inward: true) }, for: .primaryActionTriggered)
        outward.addAction(UIAction { [weak owner] _ in owner?.indent(inward: false) }, for: .primaryActionTriggered)
        undo.addAction(UIAction { [weak owner] _ in owner?.undoLast() }, for: .primaryActionTriggered)
        let fade = text("Fade", "Fade or bring back") { $0.fade() }
        fade.menu = UIMenu(children: [UIAction(title: "Move to Overflow", image: UIImage(systemName: "tray.and.arrow.down")) { [weak owner] _ in owner?.setAside() }])
        versionsHere = text("Versions", "Versions") { $0.showVersions() }
        fadedHere = text("Fade", "Fade or bring back") { $0.fade() }
        [text("[[", "Link to a note") { $0.insert("[[") }, inward, outward, undo, versionsHere, fadedHere, UIView(), hide()].forEach(keys.addArrangedSubview)
        [text("Bold", "Bold") { $0.toggle("*", older: "**") }, text("Italic", "Italic") { $0.toggle("_") }, text("Versions", "Versions") { $0.showVersions() }, fade, UIView(), hide()].forEach(selection.addArrangedSubview)
        for stack in [keys, selection] { stack.spacing = 7 }
        selection.isHidden = true
        addSubview(selection)
        choices.spacing = 7
        choiceScroll.showsHorizontalScrollIndicator = false
        choiceScroll.addSubview(choices)
        choiceScroll.isHidden = true
        let label = UILabel()
        label.attributedText = NSAttributedString(string: "New version", attributes: [.font: Theme.font(13), .foregroundColor: Theme.secondary])
        label.textAlignment = .center
        let done = text("Done", "Finish new version") { $0.endWriting() }
        done.configuration?.baseForegroundColor = Theme.accent
        let cancel = text("Cancel", "Cancel new version") { $0.endWriting(keeping: false) }
        for button in [cancel, done] { button.setContentHuggingPriority(.required, for: .horizontal) }
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [cancel, label, done].forEach(writing.addArrangedSubview)
        writing.isHidden = true
        addSubview(writing)
        for view in [keys, selection, choiceScroll, choices, writing] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(keys)
        addSubview(choiceScroll)
        NSLayoutConstraint.activate([
            keys.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), keys.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            keys.centerYAnchor.constraint(equalTo: centerYAnchor), keys.heightAnchor.constraint(equalToConstant: 42),
            selection.leadingAnchor.constraint(equalTo: keys.leadingAnchor), selection.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            selection.centerYAnchor.constraint(equalTo: centerYAnchor), selection.heightAnchor.constraint(equalToConstant: 42),
            writing.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), writing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            writing.centerYAnchor.constraint(equalTo: centerYAnchor), writing.heightAnchor.constraint(equalToConstant: 42),
            choiceScroll.leadingAnchor.constraint(equalTo: leadingAnchor), choiceScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            choiceScroll.centerYAnchor.constraint(equalTo: centerYAnchor), choiceScroll.heightAnchor.constraint(equalToConstant: 42),
            choices.leadingAnchor.constraint(equalTo: choiceScroll.contentLayoutGuide.leadingAnchor, constant: 10),
            choices.trailingAnchor.constraint(equalTo: choiceScroll.contentLayoutGuide.trailingAnchor, constant: -10),
            choices.topAnchor.constraint(equalTo: choiceScroll.contentLayoutGuide.topAnchor), choices.bottomAnchor.constraint(equalTo: choiceScroll.contentLayoutGuide.bottomAnchor),
            choices.heightAnchor.constraint(equalTo: choiceScroll.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func arrange() {
        let hasChoices = !choices.arrangedSubviews.isEmpty
        choiceScroll.isHidden = !hasChoices
        keys.isHidden = hasChoices || isWriting || hasSelection
        selection.isHidden = hasChoices || isWriting || !hasSelection
        writing.isHidden = hasChoices || !isWriting
    }

    /// What the buttons can do at the caret now.
    func update(hasSelection: Bool, canIndent: Bool, canOutdent: Bool, canUndo: Bool, hasVersions: Bool, isFaded: Bool) {
        (versionsHere.isHidden, fadedHere.isHidden) = (!hasVersions, !isFaded || hasVersions)
        (inward.isEnabled, outward.isEnabled, undo.isEnabled) = (canIndent, canOutdent, canUndo)
        guard hasSelection != self.hasSelection else { return }
        self.hasSelection = hasSelection
        arrange()
    }

    func show(_ found: [Choice]) {
        choices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for choice in found {
            let title = switch choice { case .note(_, let title, _): title; case .create(let title): "Create “\(title)”" }
            let button = UIButton(configuration: .glass())
            button.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Theme.font(13, .medium)]))
            if case .create = choice { button.configuration?.baseForegroundColor = Theme.accent } else { button.configuration?.baseForegroundColor = Theme.text }
            button.addAction(UIAction { [weak self] _ in self?.owner?.accept(choice) }, for: .primaryActionTriggered)
            choices.addArrangedSubview(button)
        }
        choiceScroll.contentOffset = .zero
        arrange()
    }
}
#endif
