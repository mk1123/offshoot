#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit

/// Find or create: the notes of a place, or what matches the search.
final class FinderController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    var onOpen: ((String) -> Void)?
    var onClose: (() -> Void)?
    /// The title of a new note, and the notes it links to.
    var onCreate: ((String, [String]) -> Void)?
    private var marked: [String] = []
    private let store: NoteStore
    private let query: String
    private let folderMenu: UIMenu
    private let related: RelatedSearch
    /// How many notes were in the folder when related notes were last looked for.
    private var asked = 0
    private let remark = UILabel()
    private let table = UITableView(frame: .zero, style: .plain)
    private let field = UITextField()
    private var sections: [(title: String?, notes: [Note])] = []
    private var newTitle: String?
    /// The note named by `newTitle` when it is in the folder but not read yet.
    private var unreadFile: String?
    private let folderButton = UIButton(configuration: .plain())
    private let sortButton = UIButton(configuration: .plain())
    /// What the rows show now, to leave the table alone when nothing changed.
    private var shown: [String] = []
    private var isWaiting = false
    private var lastQuery = ""
    private var order: NoteOrder {
        get { UserDefaults.standard.string(forKey: "sort").flatMap(NoteOrder.init) ?? .modified }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "sort"); updateSort(); list() }
    }
    /// The place whose notes are listed without a search.
    private var place: Place {
        get { Place.shown(UserDefaults.standard.string(forKey: "place")) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "place") }
    }
    private let placeControl = UISegmentedControl(items: Place.allCases.map(\.title))
    /// What notes say in answer to the question in the search.
    private var answers: [String: Question.Answer] { related.query == field.text?.trimmingCharacters(in: .whitespaces) ? related.found : [:] }
    func answer(in file: String) -> Question.Answer? { answers[file] }
    /// The note whose links are listed.
    var linkTarget: Note? { store.linked(field.text ?? "") }

    init(store: NoteStore, query: String, folderMenu: UIMenu, related: RelatedSearch) {
        (self.store, self.query, self.folderMenu, self.related) = (store, query, folderMenu, related)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.keyboardDismissMode = .interactive
        table.separatorColor = Theme.hairline
        table.sectionHeaderTopPadding = 18
        field.attributedPlaceholder = NSAttributedString(string: "Find or create a note", attributes: [.foregroundColor: Theme.secondary, .font: Theme.font(15)])
        field.font = Theme.font(15)
        field.textColor = Theme.text
        field.tintColor = Theme.accent
        field.returnKeyType = .go
        field.clearButtonMode = .whileEditing
        field.delegate = self
        field.accessibilityIdentifier = "find"
        field.text = query
        field.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .editingChanged)
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.cornerConfiguration = .capsule()
        let close = glassButton("xmark", label: "Close")
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .primaryActionTriggered)
        for each in [table, glass, close, field] { each.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(table)
        view.addSubview(glass)
        view.addSubview(close)
        glass.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor), table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor), table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            glass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), glass.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -10),
            glass.heightAnchor.constraint(equalToConstant: 48), glass.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), close.widthAnchor.constraint(equalToConstant: 48),
            close.heightAnchor.constraint(equalToConstant: 48), close.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 18), field.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: glass.contentView.topAnchor), field.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        table.contentInset.bottom = 80
        let folder = folderButton
        folder.configuration?.image = UIImage(systemName: "folder", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        folder.configuration?.imagePadding = 7
        folder.configuration?.contentInsets = .init(top: 10, leading: 24, bottom: 10, trailing: 24)
        folder.configuration?.baseForegroundColor = Theme.accent
        folder.contentHorizontalAlignment = .leading
        folder.accessibilityIdentifier = "folder"
        folder.accessibilityHint = "Chooses the folder your notes are in."
        folder.menu = folderMenu
        folder.showsMenuAsPrimaryAction = true
        sortButton.configuration?.image = UIImage(systemName: "arrow.up.arrow.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        sortButton.configuration?.imagePadding = 5
        sortButton.configuration?.contentInsets = .init(top: 10, leading: 8, bottom: 10, trailing: 24)
        sortButton.configuration?.baseForegroundColor = Theme.accent
        sortButton.accessibilityIdentifier = "sort"
        sortButton.showsMenuAsPrimaryAction = true
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sortButton.setContentHuggingPriority(.required, for: .horizontal)
        folder.configuration?.titleLineBreakMode = .byTruncatingTail
        updateSort()
        for state in [UIControl.State.normal, .selected] {
            placeControl.setTitleTextAttributes([.font: Theme.font(12, .medium), .foregroundColor: state == .selected ? Theme.text : Theme.secondary], for: state)
        }
        placeControl.accessibilityIdentifier = "places"
        placeControl.addAction(UIAction { [weak self] _ in
            guard let self, Place.allCases.indices.contains(self.placeControl.selectedSegmentIndex) else { return }
            self.place = Place.allCases[self.placeControl.selectedSegmentIndex]
            self.field.text = "" // a search looks in every place, so choosing one ends it
            self.refresh()
            self.table.contentOffset.y = -self.table.adjustedContentInset.top
        }, for: .valueChanged)
        let bar = UIStackView(arrangedSubviews: [folder, sortButton]), places = UIStackView(arrangedSubviews: [placeControl])
        places.isLayoutMarginsRelativeArrangement = true
        places.directionalLayoutMargins = .init(top: 2, leading: 20, bottom: 6, trailing: 20)
        bar.heightAnchor.constraint(equalToConstant: 52).isActive = true
        let top = UIStackView(arrangedSubviews: [bar, places])
        top.axis = .vertical
        top.frame = CGRect(x: 0, y: 0, width: 0, height: 96)
        table.tableHeaderView = top
        remark.font = Theme.font(12)
        remark.textColor = Theme.secondary
        remark.textAlignment = .center
        remark.accessibilityIdentifier = "remark"
        remark.frame = CGRect(x: 0, y: 0, width: 0, height: 52)
        table.tableFooterView = remark
        related.onChange = { [weak self] in self?.showRelated() }
        related.warm()
        refresh()
    }

    func startTyping() { field.becomeFirstResponder() }
    var scrolling: UIPanGestureRecognizer { table.panGestureRecognizer }

    private func updateSort() {
        let title = order == .modified ? "Last change" : "Date created"
        sortButton.configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: Theme.font(12, .medium)]))
        sortButton.accessibilityLabel = "Sorted by " + title.lowercased()
        let orders = [("Last Change", NoteOrder.modified), ("Date Created", .created)].map { title, order in
            UIAction(title: title, state: order == self.order ? .on : .off) { [weak self] _ in self?.order = order }
        }
        sortButton.menu = UIMenu(children: [
            UIMenu(title: "Newest first, by", options: .displayInline, children: orders),
        ])
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        related.onChange = nil
        related.clear()
    }

    /// Adds related notes below what is already listed, which stays where it is.
    private func showRelated() { list() }

    func refresh() {
        let query = field.text?.trimmingCharacters(in: .whitespaces) ?? ""
        // Notes read since the last look are looked at too, once all have been read.
        let hasMore = store.unread.isEmpty && store.count != asked
        if query != related.query || hasMore {
            asked = store.count
            related.search(query, again: hasMore) { store.find("", order: .created) }
        }
        list()
    }

    /// Redrawing the table under a finger loses the tap, so that waits until the finger is lifted.
    private func list() {
        guard !table.isTracking else {
            if !isWaiting {
                isWaiting = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.isWaiting = false; self?.list() }
            }
            return
        }
        let waiting = store.unread.count
        folderButton.configuration?.attributedTitle = AttributedString(store.folder.lastPathComponent + (waiting == 0 ? "" : "  ·  loading \(waiting) more"), attributes: AttributeContainer([.font: Theme.font(13, .medium)]))
        let query = field.text?.trimmingCharacters(in: .whitespaces) ?? ""
        newTitle = nil
        placeControl.selectedSegmentIndex = query.isEmpty ? Place.allCases.firstIndex(of: place)! : UISegmentedControl.noSegment
        if query.isEmpty {
            marked = []
            let all = store.listed(in: place, order: order)
            sections = [("Pinned", all.filter(\.isPinned)), ("Notes", all.filter { !$0.isPinned })].filter { !$0.1.isEmpty }
        } else {
            let found = store.find(query, order: order), best = store.best(for: query, in: found)
            let matching = (best.map { [$0] } ?? []) + found.filter { $0.file != best?.file }
            let groups = Question.applies(to: query) ? Question.groups(matching: matching, answers: answers, in: store) : Related.groups(query, matching: matching, answers: related.query == query ? related.answers : [:], ideas: related.query == query ? related.ideas : [:], in: store)
            sections = groups.map { ($0.title, $0.notes) }
            if answers.isEmpty, Search.couldBeTitle(query), store.titled(query) == nil { newTitle = query }
            unreadFile = newTitle.flatMap(store.unreadFile)
        }
        remark.text = query.isEmpty ? nil : related.remark
        var rows: [String] = [newTitle ?? "", unreadFile ?? "", place.rawValue] + marked
        for section in sections {
            rows.append(section.title ?? "")
            for note in section.notes { rows.append([note.file, note.title, detail(note), answers[note.file]?.words ?? ""].joined(separator: "\n")) }
        }
        guard rows != shown else { return }
        let isSame = query == lastQuery, top = table.contentOffset
        (shown, lastQuery) = (rows, query)
        table.reloadData()
        table.layoutIfNeeded()
        // New rows do not scroll the list. A new search starts at its top.
        let start = -table.adjustedContentInset.top
        let end = table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom
        table.contentOffset = CGPoint(x: 0, y: isSame ? max(start, min(top.y, end)) : start)
    }

    /// The date the list is sorted by, and how the note goes on after its title.
    private func detail(_ note: Note) -> String {
        let day = date(note), preview = note.preview
        return ["", "inbox", "pinned"].contains(preview) || preview.hasPrefix("topic/") ? day : day + "  " + preview
    }

    private func date(_ note: Note) -> String {
        let stamp = Date.ParseStrategy(format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)", timeZone: .current)
        let date = order == .modified ? note.modified : (try? Date(String(note.created.prefix(8)), strategy: stamp)) ?? note.modified
        let day: String
        if order == .modified, Calendar.current.isDateInToday(date) { day = date.formatted(date: .omitted, time: .shortened) }
        else if Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) { day = date.formatted(.dateTime.month().day()) }
        else { day = date.formatted(.dateTime.month().day().year()) }
        return day
    }

    func textFieldShouldReturn(_ field: UITextField) -> Bool {
        let query = field.text ?? ""
        if let note = store.best(for: query, in: sections.flatMap(\.notes)) { finish { $0.onOpen?(note.file) } }
        else if Question.applies(to: query), related.state == .searching { return false } // the answers come in a moment
        else if newTitle != nil { openNamed() }
        else if let note = sections.first?.notes.first { finish { $0.onOpen?(note.file) } }
        return false
    }

    private func finish(_ work: @escaping (FinderController) -> Void) {
        field.resignFirstResponder()
        work(self)
        onClose?()
    }

    private func openNamed() {
        let title = newTitle ?? "", file = unreadFile
        finish { if let file { $0.onOpen?(file) } else { $0.onCreate?(title, $0.marked) } }
    }

    /// Marks a note for the new one to link to. It shows only when the search is a thought.
    private func circle(for note: Note) -> UIView? {
        guard let newTitle, unreadFile == nil, Related.isThought(newTitle) else { return nil }
        let isOn = marked.contains(note.file), button = UIButton(type: .system)
        button.setImage(UIImage(systemName: isOn ? "checkmark.circle.fill" : "circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)), for: .normal)
        button.tintColor = isOn ? Theme.accent : Theme.faint
        button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        button.accessibilityLabel = (isOn ? "Don’t link to " : "Link to ") + note.title
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if let index = self.marked.firstIndex(of: note.file) { self.marked.remove(at: index) } else { self.marked.append(note.file) }
            self.list()
        }, for: .primaryActionTriggered)
        return button
    }

    private func title(_ section: Int) -> String? { sections[section - (newTitle == nil ? 0 : 1)].title }
    private var createSection: Int? { newTitle == nil ? nil : 0 }
    private func notes(_ section: Int) -> [Note] { sections[section - (newTitle == nil ? 0 : 1)].notes }

    func numberOfSections(in table: UITableView) -> Int { sections.count + (newTitle == nil ? 0 : 1) }
    func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { section == createSection ? 1 : notes(section).count }

    func tableView(_ table: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section != createSection, let title = title(section) else { return nil }
        let label = UILabel()
        label.attributedText = NSAttributedString(string: title, attributes: [.font: Theme.font(12, .medium), .foregroundColor: Theme.secondary])
        let holder = UIView()
        holder.backgroundColor = Theme.background
        label.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 24), label.topAnchor.constraint(equalTo: holder.topAnchor, constant: 4), label.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -6)])
        return holder
    }

    func tableView(_ table: UITableView, heightForHeaderInSection section: Int) -> CGFloat { section != createSection && title(section) != nil ? UITableView.automaticDimension : 0 }

    func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "note") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "note")
        var content = UIListContentConfiguration.subtitleCell()
        content.directionalLayoutMargins = .init(top: 15, leading: 24, bottom: 15, trailing: 24)
        content.textToSecondaryTextVerticalPadding = 7
        content.textProperties.font = Theme.font(13, .medium)
        content.textProperties.color = Theme.text
        content.textProperties.numberOfLines = 1
        content.secondaryTextProperties.font = Theme.font(12)
        content.secondaryTextProperties.color = Theme.secondary
        content.secondaryTextProperties.numberOfLines = 1
        if path.section == createSection {
            content.text = (unreadFile == nil ? "Create" : "Open") + " “\(newTitle ?? "")”"
            content.secondaryText = marked.isEmpty || unreadFile != nil ? nil : "Linked to " + Topic.notes(marked.count)
            content.textProperties.color = Theme.accent
        } else {
            let note = notes(path.section)[path.row]
            content.text = note.title
            if let answer = answers[note.file] {
                content.secondaryText = date(note) + "\n" + answer.words
                content.secondaryTextProperties.numberOfLines = 6
            } else { content.secondaryText = detail(note) }
        }
        cell.contentConfiguration = content
        cell.accessoryView = path.section == createSection ? nil : circle(for: notes(path.section)[path.row])
        cell.backgroundColor = .clear
        cell.separatorInset = UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24)
        return cell
    }

    func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) {
        if path.section == createSection { return openNamed() }
        let file = notes(path.section)[path.row].file
        finish { $0.onOpen?(file) }
    }
}

/// The topics a note can have. Typing narrows them down, or names a new one.
final class TopicController: UITableViewController {
    /// Called with the topic chosen, or nil for none.
    var onChoose: ((String?) -> Void)?
    private let current: String?, topics: [(name: String, count: Int)]
    private var choices: [Topic.Choice] = []
    private let field = UITextField()

    init(current: String?, topics: [(name: String, count: Int)]) {
        (self.current, self.topics) = (current, topics)
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        tableView.separatorColor = Theme.hairline
        tableView.keyboardDismissMode = .interactive
        field.frame = CGRect(x: 0, y: 0, width: 260, height: 36)
        field.attributedPlaceholder = NSAttributedString(string: "Topic of this note", attributes: [.foregroundColor: Theme.secondary, .font: Theme.font(15)])
        field.font = Theme.font(15)
        field.textColor = Theme.text
        field.tintColor = Theme.accent
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.accessibilityIdentifier = "topic"
        field.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .editingChanged)
        field.addAction(UIAction { [weak self] _ in if let self, let first = self.choices.first, self.field.text?.isEmpty == false { self.choose(first) } }, for: .editingDidEndOnExit)
        navigationItem.titleView = field
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        refresh()
    }

    private func refresh() {
        choices = Topic.choices(typed: field.text ?? "", current: current, topics: topics)
        tableView.reloadData()
    }

    private func choose(_ choice: Topic.Choice) {
        onChoose?(choice.name)
        dismiss(animated: true)
    }

    override func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { choices.count }

    override func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "topic") ?? UITableViewCell(style: .default, reuseIdentifier: "topic")
        let choice = choices[path.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.directionalLayoutMargins = .init(top: 10, leading: 24, bottom: 10, trailing: 24)
        content.textToSecondaryTextVerticalPadding = 4
        content.text = choice.title
        content.textProperties.font = Theme.font(13, .medium)
        content.textProperties.color = choice.isNew ? Theme.accent : Theme.text
        content.secondaryText = choice.detail.isEmpty ? nil : choice.detail
        content.secondaryTextProperties.font = Theme.font(12)
        content.secondaryTextProperties.color = Theme.secondary
        cell.contentConfiguration = content
        cell.backgroundColor = .clear
        cell.tintColor = Theme.accent
        cell.accessoryType = choice.name != nil && choice.name == current ? .checkmark : .none
        cell.separatorInset = UIEdgeInsets(top: 0, left: 24, bottom: 0, right: 24)
        return cell
    }

    override func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) { choose(choices[path.row]) }
}

/// Every version of the text chosen in the note above. Tapping one shows it there. A new one is written in the note itself.
final class VersionsController: UITableViewController {
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?
    private let passage: PassageVersions
    private let levels = UISegmentedControl()

    init(_ passage: PassageVersions) {
        self.passage = passage
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        tableView.separatorColor = Theme.hairline
        navigationItem.titleView = levels
        levels.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.passage.choose(level: self.levels.selectedSegmentIndex)
            self.refresh()
        }, for: .valueChanged)
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        refresh()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onClose?()
    }

    private func refresh() {
        let found = passage.levels
        if found.map(\.title) != (0..<levels.numberOfSegments).map({ levels.titleForSegment(at: $0) ?? "" }) {
            levels.removeAllSegments()
            for (index, level) in found.enumerated() { levels.insertSegment(withTitle: level.title, at: index, animated: false) }
            levels.sizeToFit()
        }
        levels.selectedSegmentIndex = passage.level
        tableView.reloadData()
        onChange?()
    }

    /// The row after the versions starts a new one.
    private func isNew(_ path: IndexPath) -> Bool { path.row == passage.versions.count }

    override func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { passage.versions.count + 1 }

    override func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "version") ?? UITableViewCell(style: .default, reuseIdentifier: "version")
        let isNew = isNew(path), isShowing = path.row == passage.showing
        var content = UIListContentConfiguration.cell()
        content.text = isNew ? "New version" : passage.versions[path.row].content.text
        content.textProperties.font = Theme.font(15, isNew ? .medium : .regular)
        content.textProperties.color = isNew ? Theme.accent : isShowing ? Theme.text : Theme.secondary
        content.image = UIImage(systemName: isNew ? "plus" : "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: isNew ? 13 : isShowing ? 8 : 5, weight: .medium))
        content.imageProperties.tintColor = isNew || isShowing ? Theme.accent : Theme.dot
        content.imageProperties.reservedLayoutSize = CGSize(width: 14, height: 14)
        content.imageToTextPadding = 14
        cell.contentConfiguration = content
        cell.backgroundColor = isShowing ? Theme.selectedRow : .clear
        cell.accessibilityTraits = isShowing ? [.button, .selected] : .button
        return cell
    }

    override func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) {
        if isNew(path) {
            if passage.write() { onChange?(); dismiss(animated: true) }
            return
        }
        passage.show(path.row)
        UISelectionFeedbackGenerator().selectionChanged()
        refresh()
    }

    override func tableView(_ table: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
        guard !isNew(path), passage.versions.count > 1 else { return nil }
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Remove") { [weak self] _, _, done in
            self?.passage.remove(path.row)
            done(true)
            self?.refresh()
        }])
    }
}

/// Writing set aside from the note.
final class OverflowController: UIViewController {
    let text = NoteText(part: .overflow)
    var onMoveToNote: ((NSRange) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Overflow"
        view.backgroundColor = Theme.background
        text.frame = view.bounds
        text.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(text)
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Move to Note", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            let caret = self.text.selectedRange
            if let range = caret.length > 0 ? caret : Passage.paragraph.range(around: caret, in: self.text.text) { self.onMoveToNote?(range) }
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }
}
#endif
