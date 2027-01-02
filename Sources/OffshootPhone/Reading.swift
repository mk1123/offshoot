#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit
import WebKit

extension PhoneController {
    /// Opens a page to read, over the note about it. `name` is used for a new note when the page has no title of its own.
    public func read(_ url: URL, name: String?) {
        let start = { [weak self] in
            guard let self else { return }
            self.saveNow()
            if let note = self.store.note(about: url) { self.open(note.file) }
            let reader = ReadingController(url: url, name: name, phone: self)
            reader.modalPresentationStyle = .fullScreen
            self.present(reader, animated: true)
        }
        closeSideNow()
        if presentedViewController != nil { dismiss(animated: false, completion: start) } else { start() }
    }

    /// The note about a page, made in Reading if there is none.
    func noteToWrite(about url: URL, name: String) -> String? {
        if let note = store.note(about: url) { return note.file }
        guard let made = attempt({ try store.create(title: name, in: .reading) }) else { return nil }
        guard let text = WebPage.adding(url, to: made.text), let file = attempt({ try store.update(made.file, text: text) }) else { return made.file }
        _ = attempt { try store.save() }
        return file
    }

    /// Writes a thought in a note, with the words it is about behind it.
    func write(_ thought: String, about quote: Quote?, in file: String) {
        guard let done = attempt({ try store.write(thought, behind: quote.map { [.quote($0)] } ?? [], in: file) }) else { return }
        words.add(WordLog.added(replacing: NSRange(location: 0, length: 0), in: "", with: thought))
        if file == self.file { changed(file, to: done.file) }
        saveNow()
    }

    func keep(_ quote: Quote, in file: String) {
        guard let new = attempt({ try store.keep(quote, in: file) }) else { return }
        if file == self.file { changed(file, to: new) }
        saveNow()
    }
}

/// A page to read. Words selected in it can be written about, and the thought goes in the note about the page.
final class ReadingController: UIViewController, WKNavigationDelegate, WKUIDelegate, UITextViewDelegate {
    private let asked: URL, name: String?
    private weak var phone: PhoneController?
    private let web: WKWebView
    private let top = UIView(), heading = UILabel(), box = UIVisualEffectView(effect: UIGlassEffect())
    private let about = UILabel(), field = UITextView(), hint = UILabel()
    private let add = UIButton(configuration: .plain()), highlight = UIButton(configuration: .plain())
    private let message = UILabel()
    private lazy var tall = field.heightAnchor.constraint(equalToConstant: 36)
    private var picked = "" { didSet { showPicked() } }
    private var title_ = ""
    private var file: String?
    private static let world = WKContentWorld.world(name: "offshoot")

    init(url: URL, name: String?, phone: PhoneController) {
        (asked, self.name, self.phone) = (url, name, phone)
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1" // some sites refuse browsers they do not know
        configuration.userContentController.addUserScript(WKUserScript(source: PageScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        configuration.userContentController.add(Picked { [weak self] text in
            guard let self, !self.field.isFirstResponder else { return } // the page drops its selection when the keyboard goes to the thought
            self.picked = text
        }, contentWorld: Self.world, name: "picked")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.keyboardDismissMode = .interactive
        web.underPageBackgroundColor = Theme.background
        let close = glassButton("chevron.down", label: "Close page"), safari = glassButton("safari", label: "Open in Safari")
        close.addAction(UIAction { [weak self] _ in self?.finish() }, for: .primaryActionTriggered)
        safari.addAction(UIAction { [weak self] _ in if let self { UIApplication.shared.open(self.web.url ?? self.asked) } }, for: .primaryActionTriggered)
        heading.font = Theme.font(13, .medium)
        heading.textColor = Theme.secondary
        heading.textAlignment = .center
        heading.text = name ?? asked.host()
        let bar = UIStackView(arrangedSubviews: [close, heading, safari])
        bar.spacing = 10
        for button in [close, safari] { button.widthAnchor.constraint(equalToConstant: 44).isActive = true }

        box.layer.cornerRadius = 22
        box.clipsToBounds = true
        about.font = Theme.font(12)
        about.textColor = Theme.secondary
        about.numberOfLines = 2
        field.backgroundColor = .clear
        field.font = Theme.font(15)
        field.textColor = Theme.text
        field.tintColor = Theme.accent
        field.delegate = self
        field.isScrollEnabled = false
        field.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        field.textContainer.lineFragmentPadding = 0
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.accessibilityIdentifier = "thought"
        hint.font = Theme.font(15)
        hint.textColor = Theme.faint
        add.configuration?.attributedTitle = AttributedString("Add", attributes: AttributeContainer([.font: Theme.font(14, .medium)]))
        add.configuration?.baseForegroundColor = Theme.accent
        add.addAction(UIAction { [weak self] _ in self?.addThought() }, for: .primaryActionTriggered)
        highlight.configuration?.attributedTitle = AttributedString("Highlight", attributes: AttributeContainer([.font: Theme.font(14, .medium)]))
        highlight.configuration?.baseForegroundColor = Theme.accent
        highlight.addAction(UIAction { [weak self] _ in self?.keepPicked() }, for: .primaryActionTriggered)
        for button in [add, highlight] { button.setContentHuggingPriority(.required, for: .horizontal); button.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let line = UIStackView(arrangedSubviews: [field, highlight, add])
        line.alignment = .bottom
        let stack = UIStackView(arrangedSubviews: [about, line])
        stack.axis = .vertical
        stack.spacing = 2
        message.font = Theme.font(14)
        message.textColor = Theme.secondary
        message.numberOfLines = 0
        message.textAlignment = .center
        message.isHidden = true
        for (child, parent) in [(web as UIView, view!), (bar, view!), (message, view!), (box, view!), (stack, box.contentView), (hint, box.contentView)] {
            child.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(child)
        }
        let safe = view.safeAreaLayoutGuide, low = box.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4)
        low.priority = .defaultHigh // while the keyboard is up, it stays above that instead
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4), bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16), bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16), bar.heightAnchor.constraint(equalToConstant: 44),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6), web.leadingAnchor.constraint(equalTo: view.leadingAnchor), web.trailingAnchor.constraint(equalTo: view.trailingAnchor), web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor), message.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32), message.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            box.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16), box.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16), low, box.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: box.contentView.topAnchor, constant: 8), stack.bottomAnchor.constraint(equalTo: box.contentView.bottomAnchor, constant: -6), stack.leadingAnchor.constraint(equalTo: box.contentView.leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: box.contentView.trailingAnchor, constant: -8),
            hint.leadingAnchor.constraint(equalTo: field.leadingAnchor), hint.topAnchor.constraint(equalTo: field.topAnchor, constant: 8), tall,
        ])
        web.scrollView.contentInset.bottom = 70
        showPicked()
        file = phone?.store.note(about: asked)?.file
        web.load(URLRequest(url: asked))
    }

    /// The name for a note: the page's own, else the one that came with the shared address.
    private var noteName: String { title_.isEmpty ? name ?? asked.host() ?? "Page" : title_ }

    /// Notes that are still being read could hold one about this page already, so making one waits for them.
    private func makeNote(now: Bool = false) {
        guard file == nil, let phone else { return }
        guard now || phone.store.unread.isEmpty else { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.makeNote() } }
        file = phone.noteToWrite(about: asked, name: noteName)
        if let file { phone.open(file) }
    }

    private func finish() {
        field.resignFirstResponder()
        addThought()
        makeNote(now: true)
        dismiss(animated: true)
    }

    // MARK: Writing

    private func showPicked() {
        about.text = picked.isEmpty ? nil : "“" + picked.split(whereSeparator: \.isWhitespace).joined(separator: " ") + "”"
        about.isHidden = picked.isEmpty
        hint.text = picked.isEmpty ? "What do you think?" : "What do you think of this?"
        showField()
    }

    private func showField() {
        let isEmpty = field.text.allSatisfy(\.isWhitespace)
        hint.isHidden = !field.text.isEmpty
        add.isHidden = isEmpty
        highlight.isHidden = picked.isEmpty || !isEmpty
        let size = field.sizeThatFits(CGSize(width: max(field.bounds.width, 120), height: .greatestFiniteMagnitude)).height
        tall.constant = min(max(36, size), 160)
        field.isScrollEnabled = size > 160
    }

    func textViewDidChange(_ view: UITextView) { showField() }

    private func quote() -> Quote? {
        let words = picked.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return words.isEmpty ? nil : Quote(words, title: noteName, url: URL(string: WebPage.plain(web.url ?? asked)))
    }

    private func addThought() {
        let thought = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !thought.isEmpty else { return }
        makeNote(now: true)
        guard let file, let phone else { return }
        phone.write(thought, about: quote(), in: file)
        field.text = ""
        done()
    }

    /// Keeps the words with the note, to write about later.
    private func keepPicked() {
        makeNote(now: true)
        guard let file, let phone, let quote = quote() else { return }
        phone.keep(quote, in: file)
        done()
    }

    private func done() {
        field.resignFirstResponder()
        picked = ""
        call("getSelection().removeAllRanges()")
        mark()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: The page

    private func call(_ script: String, _ arguments: [String: Any] = [:], _ done: ((Any?) -> Void)? = nil) {
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: Self.world) { done?(try? $0.get()) }
    }

    /// Marks the passages that the note has from this page.
    private func mark() {
        guard let file, let note = phone?.store.note(file) else { return }
        call("offshoot.show(quotes)", ["quotes": note.quotes(from: [web.url ?? asked, asked])])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        message.isHidden = true
        call("return offshoot.title()") { [weak self] result in
            guard let self else { return }
            let found = result as? String ?? "", url = self.web.url ?? self.asked
            // X names a post only some time after its page has loaded.
            let name = WebPage.name("", at: url) == nil ? WebPage.name(self.web.title ?? "", at: url) ?? "" : found
            self.title_ = name
            self.heading.text = self.noteName
            if !name.isEmpty { self.makeNote() }
            self.mark()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        guard (error as? URLError)?.code != .cancelled, (error as NSError).code != 102 else { return } // another page was asked for, or a file is downloaded
        message.text = "The page couldn’t be opened.\n\n\(error.localizedDescription)"
        message.isHidden = false
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }
}

/// Passes on the words selected, without keeping the page alive.
private final class Picked: NSObject, WKScriptMessageHandler {
    let work: (String) -> Void
    init(_ work: @escaping (String) -> Void) { self.work = work }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let text = message.body as? String ?? ""
        work(text.allSatisfy(\.isWhitespace) ? "" : text)
    }
}
#endif
