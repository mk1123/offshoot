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

/// Sits above the keyboard, and shows what is slow to type. With text selected it shows what can be done to that text.
final class KeyBar: UIInputView {
    private weak var owner: PhoneController?
    private let keys = UIStackView()
    private let selection = UIStackView()
    private let inward = glassButton("increase.indent", label: "Indent"), outward = glassButton("decrease.indent", label: "Outdent"), undo = glassButton("arrow.uturn.backward", label: "Undo")
    private var hasSelection = false
    /// Shown while typing only when the caret is in text that has versions, or is faded.
    private var versionsHere = UIButton(), fadedHere = UIButton()
    private let writing = UIStackView()
    /// Whether a new version is being written, which has its own two buttons.
    var isWriting = false { didSet { if isWriting != oldValue { arrange() } } }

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
        for view in [keys, selection, writing] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(keys)
        NSLayoutConstraint.activate([
            keys.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), keys.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            keys.centerYAnchor.constraint(equalTo: centerYAnchor), keys.heightAnchor.constraint(equalToConstant: 42),
            selection.leadingAnchor.constraint(equalTo: keys.leadingAnchor), selection.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            selection.centerYAnchor.constraint(equalTo: centerYAnchor), selection.heightAnchor.constraint(equalToConstant: 42),
            writing.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), writing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            writing.centerYAnchor.constraint(equalTo: centerYAnchor), writing.heightAnchor.constraint(equalToConstant: 42),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func arrange() {
        keys.isHidden = isWriting || hasSelection
        selection.isHidden = isWriting || !hasSelection
        writing.isHidden = !isWriting
    }

    /// What the buttons can do at the caret now.
    func update(hasSelection: Bool, canIndent: Bool, canOutdent: Bool, canUndo: Bool, hasVersions: Bool, isFaded: Bool) {
        (versionsHere.isHidden, fadedHere.isHidden) = (!hasVersions, !isFaded || hasVersions)
        (inward.isEnabled, outward.isEnabled, undo.isEnabled) = (canIndent, canOutdent, canUndo)
        guard hasSelection != self.hasSelection else { return }
        self.hasSelection = hasSelection
        arrange()
    }
}

/// Notes to link to, one below the other above the keyboard, while a `[[` link is being typed.
final class LinkList: UIView {
    private static let row: CGFloat = 44, mostRows: CGFloat = 4.5 // half a row shows that there are more
    private let scroll = UIScrollView(), rows = UIStackView()
    private var shown: [Choice] = []
    private lazy var tall = heightAnchor.constraint(equalToConstant: 0)
    var onChoose: ((Choice) -> Void)?
    var height: CGFloat { tall.constant }

    init() {
        super.init(frame: .zero)
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.layer.cornerRadius = 22
        glass.clipsToBounds = true
        rows.axis = .vertical
        scroll.addSubview(rows)
        addSubview(glass)
        glass.contentView.addSubview(scroll)
        for (child, parent) in [(glass as UIView, self as UIView), (scroll, glass.contentView)] {
            child.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: parent.leadingAnchor), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
                                         child.topAnchor.constraint(equalTo: parent.topAnchor), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor)])
        }
        rows.translatesAutoresizingMaskIntoConstraints = false
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([rows.leadingAnchor.constraint(equalTo: content.leadingAnchor), rows.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                                     rows.topAnchor.constraint(equalTo: content.topAnchor), rows.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                                     rows.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor), tall])
        accessibilityIdentifier = "links"
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ found: [Choice]) {
        guard found != shown else { return }
        shown = found
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for choice in found {
            let title = switch choice { case .note(_, let title, _): title; case .create(let title): "Create “\(title)”" }
            var look = UIButton.Configuration.plain()
            look.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Theme.font(14)]))
            look.titleLineBreakMode = .byTruncatingTail
            look.contentInsets = .init(top: 0, leading: 18, bottom: 0, trailing: 18)
            if case .create = choice { look.baseForegroundColor = Theme.accent } else { look.baseForegroundColor = Theme.text }
            let button = UIButton(configuration: look)
            button.contentHorizontalAlignment = .leading
            button.heightAnchor.constraint(equalToConstant: Self.row).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.onChoose?(choice) }, for: .primaryActionTriggered)
            rows.addArrangedSubview(button)
        }
        tall.constant = min(CGFloat(found.count), Self.mostRows) * Self.row
        scroll.contentOffset = .zero
        isHidden = found.isEmpty
    }
}
#endif
