#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit

/// Claude's question, above the bar. A tap closes it.
final class QuestionCard: UIView {
    private let label = UILabel()
    var onClose: (() -> Void)?

    init() {
        super.init(frame: .zero)
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.layer.cornerRadius = 22
        glass.clipsToBounds = true
        label.numberOfLines = 0
        label.font = Theme.font(15)
        for (child, parent, inset) in [(glass as UIView, self as UIView, 0.0), (label, glass.contentView, 18.0)] {
            child.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(child)
            NSLayoutConstraint.activate([child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
                                         child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)])
        }
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityIdentifier = "question"
        accessibilityTraits = .button
        accessibilityHint = "Closes it."
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ text: String, isQuestion: Bool) {
        (label.text, accessibilityLabel) = (text, text)
        label.textColor = isQuestion ? Theme.text : Theme.secondary
        isHidden = false
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    @objc private func tapped() { onClose?() }
}

extension PhoneController {
    /// Asks Claude for one question about the line of the caret, or the selected words.
    func askQuestion() {
        guard let line = Asker.line(at: page.selectedRange, in: page.text) else { return }
        guard asker.hasKey else { return enterClaudeKey("Your Claude API key") }
        if asking?.file != file || asking?.line != line { asking = (file, line, []) }
        let note = page.text ?? "", asked = asking?.asked ?? []
        questionTask?.cancel()
        question.show("Thinking of a question…", isQuestion: false)
        questionTask = Task { @MainActor [weak self, asker] in
            let result: Result<String, Error>
            do { result = .success(try await asker.ask(note: note, line: line, asked: asked)) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let text):
                self.asking?.asked.append(text)
                self.question.show(text, isQuestion: true)
            case .failure(let error):
                self.question.show(error.localizedDescription, isQuestion: false)
                if error as? Asker.Failure == .wrongKey { self.closeQuestion(); self.enterClaudeKey("Claude didn’t accept that key") }
            }
        }
    }

    func closeQuestion() {
        questionTask?.cancel()
        question.isHidden = true
    }

    private func enterClaudeKey(_ title: String) {
        let alert = UIAlertController(title: title, message: "Offshoot keeps it in this iPhone’s Keychain. When you ask for a question, the note you’re in is sent to Claude, and your Anthropic account pays for it.", preferredStyle: .alert)
        alert.addTextField { ($0.isSecureTextEntry, $0.placeholder) = (true, "sk-ant-…") }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let key = alert?.textFields?.first?.text, !key.isEmpty, SavedKey.claude.save(key) else { return }
            self?.askQuestion()
        })
        present(alert, animated: true)
    }

    /// The key for searching by subject and for questions in the search.
    func enterTypeSafeKey(_ title: String = "Your TypeSafe API key") {
        let alert = UIAlertController(title: title, message: "Offshoot keeps it in this iPhone’s Keychain. With it, a search also finds notes about a subject, and notes that answer a question. When you search, text from your notes is sent to TypeSafe, except notes tagged #private.", preferredStyle: .alert)
        alert.addTextField { ($0.isSecureTextEntry, $0.placeholder) = (true, "API key") }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let key = alert?.textFields?.first?.text, !key.isEmpty, SavedKey.typeSafe.save(key) else { return }
            self?.related.use(key: key)
            Task { @MainActor [weak self] in if await RelatedSearch.accepts(key) == false { self?.enterTypeSafeKey("TypeSafe didn’t accept that key") } }
        })
        present(alert, animated: true)
    }
}
#endif
