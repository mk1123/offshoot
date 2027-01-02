#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import SafariServices
import UIKit

/// The whole app: one note at a time, and a bar below it. Swiping along the bar goes to the previous note, and pulling from the left edge shows all notes.
public final class PhoneController: UIViewController, NoteTextOwner, UIGestureRecognizerDelegate {
    let store: NoteStore
    private let defaults: UserDefaults
    private var visited: [String]
    private var position: Int
    private(set) var page = NoteText(part: .body)
    private var neighbour: (page: NoteText, position: Int)?
    private let bar = BottomBar()
    /// All notes, over the left of the screen while it is open, and the shade over the rest.
    private var side: FinderController?
    private let shade = UIView()
    private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(pulled))
    private lazy var keys = KeyBar(owner: self)
    private let linkList = LinkList()
    /// The title line was edited, so the note takes its name from it once the caret leaves that line.
    private var hasEditedTitle = false
    private var saveTimer: Timer?
    private var places: [String: (caret: NSRange, scroll: CGPoint)] = [:]

    private let shared: NotesFolder?
    let related: RelatedSearch
    let asker: Asker
    /// Words typed each day, and who shows them.
    let words: WordLog
    public static var onWords: (@Sendable ([String: Int]) -> Void)?
    let question = QuestionCard()
    var questionTask: Task<Void, Never>?
    /// The line last asked about, and the questions given for it.
    var asking: (file: String, line: String, asked: [String])?
    var onChooseFolder: (() -> Void)?
    var onUseSamples: (() -> Void)?

    public init(store: NoteStore, shared: NotesFolder? = nil, related: RelatedSearch, asker: Asker, defaults: UserDefaults = .standard) {
        (self.related, self.asker) = (related, asker)
        words = WordLog(folder: store.folder, device: WordLog.device(defaults, kind: "iPhone"), isShared: shared != nil)
        self.store = store
        self.shared = shared
        self.defaults = defaults
        visited = (defaults.stringArray(forKey: "visited") ?? []).filter { [store] in store.note($0) != nil || store.unread.values.contains($0) }
        position = min(max(0, defaults.integer(forKey: "position")), visited.count - 1)
        if visited.isEmpty || store.note(visited[position]) == nil {
            visited.append((store.find("", order: .modified).first ?? store.createDraft()).file)
            position = visited.count - 1
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var file: String { visited[position] }
    private var opening: String?
    /// The text whose versions are listed, or that a new version is being written of.
    private var passage: PassageVersions?
    private var sessions = 0
    private lazy var images = NoteImages(folder: store.folder, isShared: shared != nil)

    /// The note that was open last.
    static func lastFile(_ defaults: UserDefaults = .standard) -> String? {
        let visited = defaults.stringArray(forKey: "visited") ?? [], position = defaults.integer(forKey: "position")
        return visited.indices.contains(position) ? visited[position] : visited.last
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        install(page, file: file)
        view.addSubview(bar)
        bar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            bar.heightAnchor.constraint(equalToConstant: 48),
        ])
        view.addSubview(question)
        question.onClose = { [weak self] in self?.closeQuestion() }
        question.translatesAutoresizingMaskIntoConstraints = false
        let aboveBar = question.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12)
        aboveBar.priority = .defaultHigh // while the keyboard is up, the question stays above that instead
        NSLayoutConstraint.activate([question.leadingAnchor.constraint(equalTo: bar.leadingAnchor), question.trailingAnchor.constraint(equalTo: bar.trailingAnchor), aboveBar,
                                     question.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -12)])
        linkList.onChoose = { [weak self] in self?.accept($0) }
        linkList.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(linkList)
        NSLayoutConstraint.activate([linkList.leadingAnchor.constraint(equalTo: bar.leadingAnchor), linkList.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
                                     linkList.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8)])
        bar.list.addAction(UIAction { [weak self] _ in self?.find(typing: false) }, for: .primaryActionTriggered)
        bar.title.addAction(UIAction { [weak self] _ in self?.find(typing: true) }, for: .primaryActionTriggered)
        bar.new.addAction(UIAction { [weak self] _ in self?.newNote() }, for: .primaryActionTriggered)
        bar.title.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.noteActions() ?? []) }])
        bar.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(swiped)))
        bar.back.addAction(UIAction { [weak self] _ in self?.goBack() }, for: .primaryActionTriggered)
        pull.delegate = self
        view.addGestureRecognizer(pull)
        shade.backgroundColor = .black
        shade.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(shadeTapped)))
        updateBar()
        images.onLoad = { [weak self] in
            guard let self, self.page.markedTextRange == nil else { return }
            self.page.restyle()
            self.neighbour?.page.restyle()
        }
        shared?.onChange = { [weak self] in self?.notesChanged() }
        shared?.openFile = { [weak self] in self?.file ?? "" }
        shared?.isBusy = { [weak self] in self?.page.markedTextRange != nil }
    }

    private func folderActions() -> [UIMenuElement] {
        var actions = [UIAction(title: "Choose Notes Folder…", image: UIImage(systemName: "folder")) { [weak self] _ in self?.closeFinder { self?.onChooseFolder?() } }]
        actions.append(UIAction(title: "TypeSafe API Key…", image: UIImage(systemName: "key")) { [weak self] _ in self?.closeFinder { self?.enterTypeSafeKey() } })
        if let onUseSamples { actions.append(UIAction(title: "Use Sample Notes", image: UIImage(systemName: "doc.text")) { [weak self] _ in self?.closeFinder(then: onUseSamples) }) }
        return actions
    }

    func closeSideNow() { closeSide(isAnimated: false) }

    private func closeFinder(then work: @escaping () -> Void) {
        if side != nil { closeSide(then: work) } else if presentedViewController != nil { dismiss(animated: true, completion: work) } else { work() }
    }

    /// Saves for the last time, before another folder is opened.
    func close() {
        leave()
        saveTimer?.invalidate()
        shared?.onChange = nil
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        shade.frame = view.bounds
        if let side, pull.state != .changed { side.view.bounds.size = sideSize; side.view.center = CGPoint(x: sideSize.width / 2, y: view.bounds.midY) }
        guard neighbour == nil else { return }
        page.frame = pageFrame
    }

    private var pageFrame: CGRect { CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width, height: view.bounds.height - view.safeAreaInsets.top) }

    // MARK: Showing notes

    private func install(_ page: NoteText, file: String) {
        closeQuestion()
        page.owner = self
        page.style.titleOfLink = { [weak self] in self?.store.resolve($0)?.title }
        page.style.images = images
        page.inputAccessoryView = keys
        page.panGestureRecognizer.require(toFail: pull)
        view.insertSubview(page, at: 0)
        page.frame = pageFrame
        guard let note = store.note(file) else { return }
        let content = note.page.body
        page.backlinks = store.backlinks(to: file).count
        page.show(content)
        page.layoutIfNeeded()
        let place = places[file]
        let caret = place?.caret ?? NSRange(location: note.isEmptyDraft ? 2 : Markdown.bodyStart(of: content.text), length: 0) // 2: after `# `, in the title
        page.selectedRange = NSMaxRange(caret) <= content.length ? caret : NSRange(location: content.length, length: 0)
        page.contentOffset = place?.scroll ?? .zero
    }

    func open(_ file: String, typing: Bool = false) {
        guard store.note(file) != nil else { // not read yet; it opens when it arrives
            opening = file
            shared?.readNow(file)
            return
        }
        opening = nil
        if file != self.file {
            leave()
            visited = Array(visited.prefix(position + 1)) + [file]
            position = visited.count - 1
            replacePage()
        }
        if typing { page.becomeFirstResponder() }
    }

    private func replacePage() {
        let old = page
        page = NoteText(part: .body)
        install(page, file: file)
        old.removeFromSuperview()
        updateBar()
        remember()
    }

    /// Saves the note and forgets it if nothing was written in it.
    private func leave() {
        endWriting()
        passage = nil
        places[file] = (page.selectedRange, page.contentOffset)
        page.resignFirstResponder()
        showLinkChoices([])
        nameAfterTitle()
        saveNow()
        store.finishDraft(file)
        if store.discardUnusedDraft(file) {
            visited.remove(at: position)
            position = max(0, position - 1)
        }
    }

    private func updateBar() {
        let title = store.note(file)?.title ?? ""
        bar.show(title: title == "Untitled" ? "New note" : title)
        bar.back.isEnabled = place(back: true) != nil
        updateKeys()
    }

    /// Counted when a note opens, after a save and when other notes change, so typing does not wait for it.
    private func updateBacklinks() { page.backlinks = store.backlinks(to: file).count }

    private func updateKeys() {
        let caret = page.selectedRange, content = store.note(file)?.page.body
        keys.update(hasSelection: caret.length > 0, canIndent: page.canIndent(inward: true), canOutdent: page.canIndent(inward: false), canUndo: store.canUndo(file),
                    hasVersions: content?.span(at: caret) { $0.variants != nil } != nil, isFaded: content?.span(at: caret, where: \.isGhost) != nil)
    }

    private func remember() {
        defaults.set(visited.suffix(50).map { $0 }, forKey: "visited")
        defaults.set(position - max(0, visited.count - 50), forKey: "position")
    }

    // MARK: The previous note

    @objc private func swiped(_ pan: UIPanGestureRecognizer) {
        let width = view.bounds.width, x = pan.translation(in: view).x
        switch pan.state {
        case .began:
            page.resignFirstResponder()
        case .changed:
            follow(x)
        case .ended, .cancelled:
            guard let target = neighbour?.position else { return settle(to: 0) }
            let speed = pan.velocity(in: view).x
            let goes = pan.state == .ended && (target < position ? x > width * 0.35 || speed > 500 && x > 0 : x < -width * 0.35 || speed < -500 && x < 0)
            if goes { arrive(speed: speed) } else { settle(to: 0) }
        default: settle(to: 0)
        }
    }

    /// Finishes the move to the neighbouring note.
    private func arrive(speed: CGFloat) {
        guard let (next, target) = neighbour else { return }
        let width = view.bounds.width, isBack = target < position, old = page
        UIView.animate(springDuration: 0.32, bounce: 0, initialSpringVelocity: abs(speed) / width) {
            old.transform = CGAffineTransform(translationX: isBack ? width : -width, y: 0)
            next.transform = .identity
        } completion: { _ in old.removeFromSuperview() }
        // The empty note being left is removed only now, so `target` still counts it.
        let file = visited[target]
        neighbour = nil
        leave()
        page = next
        position = visited.indices.contains(target) && visited[target] == file ? target : visited.lastIndex(of: file) ?? position
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        updateBar()
        remember()
    }

    /// The nearest note before or after this one that can be shown.
    private func place(back: Bool) -> Int? {
        var target = position + (back ? -1 : 1)
        while visited.indices.contains(target), store.note(visited[target]) == nil || visited[target] == file { target += back ? -1 : 1 }
        return visited.indices.contains(target) ? target : nil
    }

    private func goBack() {
        guard neighbour == nil, place(back: true) != nil else { return }
        page.resignFirstResponder()
        follow(0.1)
        arrive(speed: 0)
    }

    private func follow(_ x: CGFloat) {
        let width = view.bounds.width
        guard let target = place(back: x > 0) else {
            neighbour?.page.removeFromSuperview()
            neighbour = nil
            page.transform = CGAffineTransform(translationX: x / 5, y: 0) // nothing further this way
            return
        }
        if neighbour?.position != target {
            neighbour?.page.removeFromSuperview()
            let next = NoteText(part: .body)
            install(next, file: visited[target])
            neighbour = (next, target)
        }
        page.transform = CGAffineTransform(translationX: x, y: 0)
        neighbour?.page.transform = CGAffineTransform(translationX: x > 0 ? x - width : x + width, y: 0)
    }

    private func settle(to x: CGFloat) {
        let width = view.bounds.width, side = neighbour, isBack = (side?.position ?? position) < position
        neighbour = nil
        UIView.animate(springDuration: 0.3, bounce: 0) {
            self.page.transform = .identity
            side?.page.transform = CGAffineTransform(translationX: isBack ? -width : width, y: 0)
        } completion: { _ in side?.page.removeFromSuperview() }
    }

    // MARK: Finding and creating

    func noteText(_ view: NoteText, search tag: String) { closeFinder { [weak self] in self?.find(typing: false, query: tag) } }

    private func find(typing: Bool, query: String = "") {
        showSide(query: query)
        moveSide(to: 1)
        if typing { side?.startTyping() }
    }

    func noteTextShowsBacklinks(_ view: NoteText) {
        guard let note = store.note(file) else { return }
        find(typing: false, query: "[[" + store.linkTarget(for: note) + "]]")
    }

    /// Scrolls to where this note links to `target`, and marks the place for a moment.
    private func showReference(to target: Note) {
        guard target.file != file, let link = store.links(to: target, in: page.text).first else { return }
        mark(link)
    }

    private func mark(_ link: NSRange) {
        let page = page
        page.selectedRange = NSRange(location: NSMaxRange(link), length: 0)
        page.scrollRangeToVisible(link)
        page.passage = link
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if page.passage == link, self?.passage == nil { page.passage = nil } }
    }

    // MARK: The list of notes

    private var sideSize: CGSize { CGSize(width: min(view.bounds.width - 44, 420), height: view.bounds.height) }

    private func showSide(query: String = "") {
        closeSide(isAnimated: false)
        page.resignFirstResponder()
        saveNow()
        let finder = FinderController(store: store, query: query, folderMenu: UIMenu(children: folderActions()), related: related)
        finder.onOpen = { [weak self, weak finder] file in
            guard let self else { return }
            let target = finder?.linkTarget, answer = finder?.answer(in: file)
            self.open(file)
            if let answer, file == self.file, let range = NoteStore.place(of: answer, in: self.page.text) { self.mark(range) }
            if let target, file == self.file { self.showReference(to: target) }
        }
        finder.onCreate = { [weak self] title, files in
            guard let self, let (note, caret) = self.attempt({ try self.store.create(title: title, linkingTo: files) }) else { return }
            self.places[note.file] = (NSRange(location: caret, length: 0), .zero)
            self.open(note.file, typing: true)
        }
        finder.onClose = { [weak self] in self?.closeSide() }
        side = finder
        shade.frame = view.bounds
        shade.alpha = 0
        view.addSubview(shade)
        addChild(finder)
        finder.view.frame = CGRect(origin: .zero, size: sideSize)
        finder.view.accessibilityViewIsModal = true
        finder.scrolling.require(toFail: pull)
        view.addSubview(finder.view)
        finder.didMove(toParent: self)
        finder.view.layoutIfNeeded()
        finder.view.transform = CGAffineTransform(translationX: -sideSize.width, y: 0)
    }

    /// How much of the list is in view, from 0 to 1.
    private func placeSide(_ share: CGFloat) {
        side?.view.transform = share == 1 ? .identity : CGAffineTransform(translationX: (share - 1) * sideSize.width, y: 0)
        shade.alpha = share * 0.25
    }

    private func moveSide(to share: CGFloat, speed: CGFloat = 0, then done: (() -> Void)? = nil) {
        UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: abs(speed) / sideSize.width) { self.placeSide(share) } completion: { _ in done?() }
    }

    private func closeSide(isAnimated: Bool = true, speed: CGFloat = 0, then done: (() -> Void)? = nil) {
        guard let side else { done?(); return }
        self.side = nil
        side.view.endEditing(true)
        side.willMove(toParent: nil)
        let width = sideSize.width
        let end = { [shade] in
            side.view.removeFromSuperview()
            side.removeFromParent()
            if self.side == nil { shade.removeFromSuperview() }
            done?()
        }
        guard isAnimated else { return end() }
        UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: abs(speed) / width) {
            side.view.transform = CGAffineTransform(translationX: -width, y: 0)
            self.shade.alpha = 0
        } completion: { _ in end() }
    }

    @objc private func shadeTapped() { closeSide() }

    @objc private func pulled(_ pan: UIPanGestureRecognizer) {
        let width = sideSize.width, x = pan.translation(in: view).x, speed = pan.velocity(in: view).x
        switch pan.state {
        case .began:
            isPullingOpen = side == nil
            if isPullingOpen { showSide() }
        case .changed:
            placeSide(min(1, max(0, (isPullingOpen ? x : width + x) / width)))
        case .ended, .cancelled:
            let share = (isPullingOpen ? x : width + x) / width
            if abs(speed) > 400 ? speed > 0 : share > 0.5 { moveSide(to: 1, speed: speed) } else { closeSide(speed: speed) }
        default: break
        }
    }

    private var isPullingOpen = false

    /// The list is pulled out from the left margin, and pushed back from anywhere.
    public func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let place = touch.location(in: view)
        return side != nil || presentedViewController == nil && place.x < 40 && !bar.frame.insetBy(dx: 0, dy: -8).contains(place)
    }

    public func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let speed = pull.velocity(in: view)
        return abs(speed.x) > abs(speed.y) && (side == nil ? speed.x > 0 : speed.x < 0)
    }

    public func newNote() {
        presentedViewController?.dismiss(animated: false)
        closeSide(isAnimated: false)
        guard store.note(file)?.isEmptyDraft != true else { _ = page.becomeFirstResponder(); return }
        open(store.createDraft().file, typing: true)
    }

    private func noteActions() -> [UIMenuElement] {
        guard let note = store.note(file) else { return [] }
        return [
            UIAction(title: "Ask Me a Question", image: UIImage(systemName: "questionmark.bubble")) { [weak self] _ in self?.askQuestion() },
            UIAction(title: "Add to Change Log", image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in self?.addToChangeLog() },
            UIAction(title: "Overflow", image: UIImage(systemName: "tray.and.arrow.down")) { [weak self] _ in self?.showOverflow() },
            UIAction(title: note.isPinned ? "Unpin" : "Pin to Top", image: UIImage(systemName: note.isPinned ? "pin.slash" : "pin")) { [weak self] _ in self?.togglePin() },
            UIMenu(title: "Move to", subtitle: note.place.title, image: UIImage(systemName: "folder"), children: Place.allCases.map { place in
                UIAction(title: place.title, subtitle: place.about, state: place == note.place ? .on : .off) { [weak self] _ in self?.move(to: place) }
            }),
            UIAction(title: "Topic…", subtitle: note.topic ?? NoteStore.noTopic, image: UIImage(systemName: "number")) { [weak self] _ in self?.chooseTopic() },
            UIAction(title: "Rename…", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.rename() },
            UIAction(title: "Share as Markdown…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.share() },
            UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.delete() },
        ]
    }

    private func togglePin() {
        let old = file
        if let new = attempt({ try store.toggle(tag: Tag.pinned, on: old) }) { changed(old, to: new) }
    }

    private func move(to place: Place) {
        saveNow() // what was typed is saved first, with its own date
        let old = file, caret = page.selectedRange
        guard let new = attempt({ try store.move(old, to: place) }) else { return }
        changed(old, to: new)
        if NSMaxRange(caret) <= (page.text as NSString).length { page.selectedRange = caret }
    }

    private func chooseTopic() {
        page.resignFirstResponder()
        let sheet = TopicController(current: store.note(file)?.topic, topics: store.topics)
        sheet.onChoose = { [weak self] name in
            guard let self else { return }
            let old = self.file
            if let new = self.attempt({ try self.store.setTopic(name, on: old) }) { self.changed(old, to: new) }
        }
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func rename() {
        guard store.unread.isEmpty else { // links to this note in notes not read yet would be missed
            let wait = UIAlertController(title: "Your notes are still loading", message: "You can rename this note once they have all loaded, so that links to it can be updated.", preferredStyle: .alert)
            wait.addAction(UIAlertAction(title: "OK", style: .default))
            return present(wait, animated: true)
        }
        let alert = UIAlertController(title: "Rename", message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = self.store.note(self.file)?.title; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Rename", style: .default) { [weak self, weak alert] _ in
            guard let self, let title = alert?.textFields?.first?.text else { return }
            let old = self.file
            if let new = self.attempt({ try self.store.rename(old, to: title) }) ?? nil { self.changed(old, to: new) }
            self.saveNow()
        })
        present(alert, animated: true)
    }

    private func share() {
        saveNow()
        guard let note = store.note(file), let markdown = store.markdown(file) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(note.title + ".md")
        guard attempt({ try Data(markdown.utf8).write(to: url) }) != nil else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = bar.title
        present(sheet, animated: true)
    }

    private func delete() {
        let alert = UIAlertController(title: "Delete “\(store.note(file)?.title ?? "")”?", message: nil, preferredStyle: .actionSheet)
        alert.popoverPresentationController?.sourceView = bar.title
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.saveNow()
            let file = self.file
            guard self.attempt({ try self.store.trash(file) }) != nil else { return }
            self.visited.removeAll { $0 == file }
            if self.visited.isEmpty { self.visited = [(self.store.find("", order: .modified).first ?? self.store.createDraft()).file] }
            self.position = min(self.position, self.visited.count - 1)
            self.replacePage()
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    private func showOverflow() {
        page.resignFirstResponder()
        let sheet = OverflowController()
        sheet.text.owner = self
        sheet.text.style.titleOfLink = page.style.titleOfLink
        sheet.text.show(store.note(file)?.page.overflow ?? Content())
        sheet.onMoveToNote = { [weak self, weak sheet] range in
            guard let self, let sheet else { return }
            if self.perform(.bringBack(range: range, to: self.page.selectedRange.location)) != nil { sheet.text.change(to: self.store.note(self.file)?.page.overflow ?? Content()) }
        }
        present(UINavigationController(rootViewController: sheet), animated: true)
    }

    // MARK: Writing

    func noteText(_ view: NoteText, made edits: [(range: NSRange, text: String)]) {
        let old = file, title = titleLine
        let new = attempt { () -> String in
            var file = old
            let session = edits.count > 1 ? nextSession() : nil // edits made together are undone together
            for edit in edits {
                let passage = view.part == .body ? self.passage : nil, old = store.note(file)?.page.body.text ?? ""
                if !view.isPasting, edits.count == 1 { words.add(WordLog.added(replacing: edit.range, in: store.note(file)?.page[view.part].text ?? "", with: edit.text)) }
                file = try store.type(file, part: view.part, replacing: edit.range, with: edit.text, joining: passage?.writing == nil ? nil : passage?.range, session: session)
                passage?.follow(edit.range, in: old, with: edit.text)
            }
            guard store.note(file)?.page[view.part].text != view.text else { return file }
            return try store.update(file, part: view.part, text: view.text) // what is on screen always wins
        } ?? old
        if passage?.writing == nil { passage = nil }
        changed(old, to: new)
        if view.part == .body, titleLine != title { hasEditedTitle = true }
        showPassage()
        updateLinkChoices()
    }

    func changed(_ old: String, to new: String) {
        if new != old {
            visited = visited.map { $0 == old ? new : $0 }
            places[new] = places.removeValue(forKey: old)
            remember()
        }
        if let content = store.note(file)?.page.body { page.change(to: content) }
        updateBar()
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.saveNow() } }
    }

    @discardableResult
    func perform(_ command: Command, session: Int? = nil) -> NSRange? {
        let old = file
        guard let done = attempt({ try store.perform(command, on: old, by: .me, session: session) }) else { return nil }
        changed(old, to: done.file)
        return done.range
    }

    func noteText(_ view: NoteText, canUndo isRedo: Bool) -> Bool { isRedo ? store.canRedo(file) : store.canUndo(file) }

    func noteText(_ view: NoteText, undo isRedo: Bool) {
        let old = file, text = store.note(old)?.page.body.text ?? "", title = titleLine
        guard let step = attempt({ try isRedo ? store.redo(old) : store.undo(old) }) ?? nil else { return }
        followPassage(from: text)
        changed(old, to: step.file)
        if titleLine != title { hasEditedTitle = true }
        if view.part == .overflow, let content = store.note(file)?.page.overflow { view.change(to: content) }
        guard step.part == view.part else { return }
        view.selectedRange = NSRange(location: NSMaxRange(step.range), length: 0)
        view.scrollRangeToVisible(step.range)
    }

    func noteText(_ view: NoteText, open target: String) {
        if store.resolve(target) == nil, let file = store.unreadFile(for: target) { presentedViewController?.dismiss(animated: true); return open(file) }
        let isID = target.count == 12 && target.allSatisfy(\.isNumber)
        guard let note = store.resolve(target) ?? (!isID && Search.couldBeTitle(target) ? attempt { try store.create(title: target) } : nil) else {
            let gone = UIAlertController(title: "This note isn’t here", message: "The link leads to a note that is not in your folder.", preferredStyle: .alert)
            gone.addAction(UIAlertAction(title: "OK", style: .default))
            return (presentedViewController ?? self).present(gone, animated: true)
        }
        presentedViewController?.dismiss(animated: true)
        open(note.file)
    }

    /// Shows a website over the note. Done, or a swipe from the left edge, comes back to it.
    func noteText(_ view: NoteText, open website: URL) {
        saveNow()
        // The page a note is about opens where it can be written about.
        if let about = WebPage.address(ofNote: page.text), WebPage.key(about) == WebPage.key(website) { return read(website, name: store.note(file)?.title) }
        let page = SFSafariViewController(url: website)
        page.preferredControlTintColor = Theme.accent
        (presentedViewController ?? self).present(page, animated: true)
    }

    func noteTextMovedCaret(_ view: NoteText) {
        updateLinkChoices()
        updateKeys()
        // The caret also moves in the middle of an edit, so look once that is over.
        if hasEditedTitle, view === page { DispatchQueue.main.async { [weak self] in self?.titleMayBeDone() } }
        guard passage?.writing != nil, view.style.edits.isEmpty else { return }
        // Moving the cursor away from the new version finishes it. The caret also moves in the middle of an edit, so look once that is over.
        DispatchQueue.main.async { [weak self] in
            guard let self, view === self.page, let passage = self.passage, passage.writing != nil, view.markedTextRange == nil else { return }
            let caret = view.selectedRange
            guard caret.location < passage.range.location || NSMaxRange(caret) > NSMaxRange(passage.range) else { return }
            self.endWriting()
            if NSMaxRange(caret) <= (view.text as NSString).length { view.selectedRange = caret }
        }
    }

    private var titleLine: String? {
        guard let text = store.note(file)?.text, let range = Markdown.headingText(of: text) else { return nil }
        return (text as NSString).substring(with: range)
    }

    private func titleMayBeDone() {
        guard hasEditedTitle, page.markedTextRange == nil else { return }
        let caret = page.selectedRange
        if let range = Markdown.headingText(of: page.text), caret.location <= NSMaxRange(range), page.isFirstResponder { return }
        nameAfterTitle()
    }

    private func nameAfterTitle() {
        guard hasEditedTitle else { return }
        hasEditedTitle = false
        let old = file
        if let new = attempt({ try store.followHeading(old) }) ?? nil { changed(old, to: new) }
    }

    public func saveNow() {
        saveTimer?.invalidate()
        saveTimer = nil
        let old = file
        if let new = attempt({ try store.settleDraftName(old) }) ?? nil {
            visited = visited.map { $0 == old ? new : $0 }
            places[new] = places.removeValue(forKey: old)
            remember()
            updateBar()
        }
        _ = attempt { try store.save() }
        shareWords()
        updateBacklinks()
    }

    /// Saves the words counted, and gives the widget the words of every device.
    func shareWords() {
        words.save { [words] in DispatchQueue.global(qos: .utility).async { Self.onWords?(words.total()) } }
    }

    /// Picks up changes made on the Mac.
    public func reload() {
        guard page.markedTextRange == nil else { return } // a character is still being composed
        store.reload(keeping: [file])
        notesChanged()
    }

    private func notesChanged() {
        followPassage(from: page.text)
        images.forget()
        if let content = store.note(file)?.page.body { page.change(to: content) }
        updateBar()
        updateBacklinks()
        side?.refresh()
        if let opening, store.note(opening) != nil { open(opening) }
    }

    func attempt<T>(_ work: () throws -> T) -> T? {
        do { return try work() } catch is Refusal { return nil } catch {
            if presentedViewController == nil {
                let alert = UIAlertController(title: "Your last change couldn’t be saved", message: "Offshoot will keep trying while it’s open.\n\n\(error.localizedDescription)", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
            }
            return nil
        }
    }

    // MARK: The keys above the keyboard

    func insert(_ text: String) { page.insertText(text) }
    func indent(inward: Bool) { page.indent(inward: inward) }
    func toggle(_ mark: String, older: String? = nil) { page.toggle(mark, older: older) }
    func undoLast() { page.undoManager?.undo() }
    func hideKeyboard() { endWriting(); page.resignFirstResponder(); showLinkChoices([]); nameAfterTitle() }

    /// The selection, or the sentence at the caret.
    func fade() {
        let content = store.note(file)?.page.body ?? Content(), caret = page.selectedRange
        if let index = content.span(at: caret, where: \.isGhost) { perform(.unghost(part: .body, passage: index)) }
        else if let range = caret.length > 0 ? caret : Passage.sentence.range(around: caret, in: content.text) { perform(.ghost(part: .body, range: range)) }
        page.selectedRange = NSRange(location: NSMaxRange(caret), length: 0)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func setAside() {
        let caret = page.selectedRange
        guard let range = caret.length > 0 ? caret : Passage.sentence.range(around: caret, in: page.text) else { return }
        perform(.setAside(range: range))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Versions

    func showVersions() {
        endWriting()
        let session = nextSession()
        guard let passage = PassageVersions(selection: page.selectedRange, part: .body,
                                            content: { [weak self] in self.flatMap { $0.store.note($0.file)?.page.body } ?? Content() },
                                            run: { [weak self] in self?.perform($0, session: session) }) else { return }
        self.passage = passage
        showPassage()
        let sheet = VersionsController(passage)
        sheet.onChange = { [weak self] in self?.showPassage() }
        sheet.onClose = { [weak self] in self?.versionsClosed() }
        page.resignFirstResponder()
        // The list is about the text chosen, so the note only scrolls while it is open.
        page.isEditable = false
        page.isSelectable = false
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.detents = [.custom(identifier: .init("short")) { _ in 290 }]
        navigation.sheetPresentationController?.largestUndimmedDetentIdentifier = .init("short")
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        page.scrollRangeToVisible(passage.range)
        present(navigation, animated: true)
    }

    private func nextSession() -> Int { sessions += 1; return sessions }

    private func versionsClosed() {
        page.isSelectable = true
        page.isEditable = true
        guard let passage else { return }
        page.becomeFirstResponder()
        let end = NSRange(location: NSMaxRange(passage.range), length: 0)
        guard passage.writing != nil else {
            page.selectedRange = passage.range // stays selected, as on the Mac
            self.passage = nil
            updateKeys()
            return showPassage()
        }
        // A word is usually replaced, and longer text usually changed in part.
        page.selectedRange = passage.levels.first?.title == "Word" ? passage.range : end
        showPassage()
    }

    /// Shows which text is chosen, and whether a new version of it is being written.
    private func showPassage() {
        page.passage = passage?.range
        page.style.joining = passage?.writing == nil ? nil : passage?.range
        keys.isWriting = passage?.writing != nil
        updateKeys()
    }

    /// Finishes the new version being written, or drops it.
    func endWriting(keeping: Bool = true) {
        guard let passage, passage.writing != nil else { return }
        if keeping { passage.finish() } else { passage.cancel() }
        self.passage = nil
        showPassage()
        page.selectedRange = NSRange(location: min(NSMaxRange(passage.range), (page.text as NSString).length), length: 0)
    }

    func noteTextFinishes(_ view: NoteText) -> Bool {
        guard view === page, let passage, passage.writing != nil, !(page.text as NSString).substring(with: passage.range).contains(where: \.isNewline) else { return false }
        endWriting()
        return true
    }

    /// Follows undo or a change from another device, which may have taken the new version away.
    private func followPassage(from old: String) {
        guard let passage else { return }
        passage.follow(changeFrom: old)
        if passage.writing == nil, presentedViewController == nil { self.passage = nil }
        showPassage()
    }

    private func updateLinkChoices() {
        guard page.selectedRange.length == 0, page.markedTextRange == nil, page.isFirstResponder, let link = Links.unfinished(caret: page.selectedRange.location, in: page.text) else { return showLinkChoices([]) }
        showLinkChoices(store.choices(for: link.query, excluding: file, limit: 20))
    }

    private func showLinkChoices(_ found: [Choice]) {
        linkList.show(found)
        page.coveredByList = linkList.isHidden ? 0 : linkList.height + 8
    }

    func accept(_ choice: Choice) {
        guard let link = Links.unfinished(caret: page.selectedRange.location, in: page.text) else { return }
        let target: String? = switch choice {
        case .note(let file, _, _): store.note(file).map(store.linkTarget)
        case .create(let title): store.unreadFile(for: title) != nil ? title : attempt { try store.create(title: title) }.map(store.linkTarget)
        }
        guard let target else { return }
        var range = link.range
        if (page.text as NSString).substring(from: NSMaxRange(range)).hasPrefix("]]") { range.length += 2 }
        page.selectedRange = range
        page.insertText(target + "]]")
    }
}
#endif
