import AppKit
import OffshootStyle
import OffshootCore

/// The window: the search, the list of matching notes, and the notes open side by side.
public final class Workspace: NSObject, NSWindowDelegate, NSTextViewDelegate, NoteTextViewOwner, NSMenuItemValidation {
    public let window: NSWindow
    let store: NoteStore
    let strip = PaneStrip()
    let bar = SearchBar()
    let list = NoteList()
    let placeBar = PlaceBar()
    let toast = Toast()
    let questionCard = QuestionCard()
    let asker: Asker
    /// Words typed each day, for the widget on the iPhone.
    let words: WordLog
    var questionTask: Task<Void, Never>?
    /// The line last asked about, and the questions given for it.
    var asking: (file: String, line: String, asked: [String])?
    private(set) var focused: PaneView!

    let related: RelatedSearch
    private let defaults: UserDefaults
    private let root = RootView()
    private let linkCard = CardView()
    private let linkList = ChoiceList()
    private enum Suggestions { case notes([Choice]), tags([String]), page(URL) }
    private var suggestions = Suggestions.notes([])
    private let versionsCard = CardView()
    private let versionsList = VersionsList()
    private let images: NoteImages
    private var versions: VersionsSession?
    /// The new version being written in a note.
    private var writing: (pane: PaneView, passage: PassageVersions, session: Int)?
    /// Whether the new version being written is of the whole note. Return then adds a line, and Escape keeps it.
    private var isRevising = false
    /// The web page that a note is being chosen for, in its pane, and the pane of the note it is beside.
    private var replacing: (pane: PaneView, web: WebPane, host: PaneView?)?
    /// A pane just opened, until a note is chosen for it in the search, and the pane that was in use before.
    private var newPane: (pane: PaneView, origin: PaneView)?
    private var sessionCount = 0
    /// Where the `[[` the user dismissed with Escape starts.
    private var dismissedLink: Int?
    /// The notes visited, last first. Notes only stepped past are left out.
    private var recent: [String] { didSet { if recent != oldValue { defaults.set(recent, forKey: "recentNotes") } } }
    /// Caret and scroll position of each note visited since launch.
    private var places: [String: (caret: NSRange, scroll: CGFloat)] = [:]
    private var saveTimer: Timer?
    private var watcher: DispatchSourceFileSystemObject?
    /// The store's `otherChanges` when the panes and the list last showed everything.
    private var shownChanges = 0
    private var isSyncing = false
    private var isShowingError = false
    private(set) var textSize: CGFloat
    private var order: NoteOrder
    /// Notes whose groups are folded, and those whose faded text is out of sight.
    var foldedGroups: Set<String> { didSet { defaults.set(foldedGroups.sorted(), forKey: "foldedGroups") } }
    var hiddenFaded: Set<String> { didSet { defaults.set(hiddenFaded.sorted(), forKey: "hiddenFaded") } }
    var sideTimer: Timer?
    /// The paragraph being written from points.
    var drafting: Drafting?
    /// Notes whose points he closed.
    var hiddenPoints: Set<String> { didSet { defaults.set(hiddenPoints.sorted(), forKey: "hiddenPoints") } }
    /// The topics folded in each place, as `ideas/self`.
    private var foldedTopics: Set<String> { didSet { defaults.set(foldedTopics.sorted(), forKey: "foldedTopics") } }
    /// The places whose notes are listed under their topics.
    private var groupedPlaces: Set<Listing> { didSet { defaults.set(groupedPlaces.map(\.rawValue).sorted(), forKey: "groupedPlaces") } }
    /// What the list shows without a search.
    private(set) var place: Listing { didSet { defaults.set(place.rawValue, forKey: "place") } }
    /// Notes moved or given a topic since anything else changed, for Undo: each note with the place it came from, or nil when its topic changed.
    private var moves: [(notes: [(file: String, from: Place?)], wasStepping: Bool)] = []
    /// Where the note in use was in the list before it moved out, so that stepping goes on from there.
    private var movedFrom: (file: String, place: Listing, row: Int)?

    public init(folder: URL, defaults: UserDefaults = .standard, related: RelatedSearch = RelatedSearch(send: nil), asker: Asker = Asker(key: { nil }, send: { _ in throw Asker.Failure.offline })) throws {
        (self.related, self.asker) = (related, asker)
        store = try NoteStore(folder: folder)
        self.defaults = defaults
        words = WordLog(folder: folder, device: WordLog.device(defaults, kind: "Mac"), isShared: false)
        let size = defaults.double(forKey: "textSize")
        textSize = size == 0 ? Theme.defaultTextSize : size
        order = defaults.string(forKey: "sort").flatMap(NoteOrder.init) ?? .created
        place = defaults.string(forKey: "place").flatMap(Listing.init(rawValue:)) ?? .place(.journal)
        hiddenPoints = Set(defaults.stringArray(forKey: "hiddenPoints") ?? [])
        foldedGroups = Set(defaults.stringArray(forKey: "foldedGroups") ?? [])
        hiddenFaded = Set(defaults.stringArray(forKey: "hiddenFaded") ?? [])
        recent = defaults.stringArray(forKey: "recentNotes") ?? []
        groupedPlaces = Set((defaults.stringArray(forKey: "groupedPlaces") ?? []).compactMap(Listing.init(rawValue:)))
        foldedTopics = Set(defaults.stringArray(forKey: "foldedTopics") ?? [])
        images = NoteImages(folder: folder, isShared: false)
        window = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 860),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Offshoot"
        (window as? NoteWindow)?.link = { [weak self] in self?.current?.link }
        (window as? NoteWindow)?.undoMove = { [weak self] in self?.bar.isActive == true && self?.undoMove() == true }
        images.onLoad = { [weak self] in self?.strip.panes.forEach { $0.text.restyle(); $0.text.sizeToFit() } }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar() // centres the window buttons in the taller search bar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.backgroundColor = Theme.background
        window.minSize = NSSize(width: 760, height: 420)
        window.contentView = root
        window.delegate = self
        window.center()

        root.bar = bar
        root.list = list
        root.strip = strip
        root.placeBar = placeBar
        root.toast = toast
        root.questionCard = questionCard
        placeBar.onChoose = { [weak self] in self?.show($0) }
        placeBar.onDrop = { [weak self] in self?.move($0, to: $1) }
        root.showsList = !defaults.bool(forKey: "hidesList")
        if let width = defaults.object(forKey: "listWidth") as? Double { root.listWidth = width }
        root.edge.onStart = { [weak self] in
            let width = self?.list.frame.width ?? Theme.listWidth
            return { self?.root.listWidth = width + $0 }
        }
        root.edge.onReset = { [weak self] in
            self?.root.listWidth = Theme.listWidth
            self?.root.layoutSubtreeIfNeeded()
        }
        root.edge.onEnd = { [weak self] in if let self { self.defaults.set(Double(self.root.listWidth), forKey: "listWidth") } }
        if let width = defaults.object(forKey: "overflowWidth") as? Double { strip.overflowWidth = width }
        strip.onResize = { [weak self] in
            guard let self else { return }
            self.defaults.set(Double(self.strip.overflowWidth), forKey: "overflowWidth")
            self.placeVersions()
            self.remember()
        }
        [strip, list, placeBar, root.line, root.edge, bar, root.help, linkCard, versionsCard, toast, questionCard].forEach(root.addSubview)
        linkCard.addSubview(linkList)
        linkCard.isHidden = true
        versionsCard.addSubview(versionsList)
        versionsCard.isHidden = true
        versionsList.onRemove = { [weak self] in self?.removeVersion($0) }
        versionsList.onSelect = { [weak self] in self?.selectVersion($0) }
        versionsList.onLevel = { [weak self] in self?.changeLevel(to: $0) }
        versionsList.onAccept = { [weak self] in self?.acceptVersion() }
        versionsList.onWrite = { [weak self] insert in
            guard let self, let view = self.versions?.pane.text, self.writeVersion(replacing: true) else { return }
            insert(view)
        }
        versionsList.onCancel = { [weak self] in self?.cancelVersions() }
        linkList.onAccept = { [weak self] in self?.acceptLink(beside: false) }
        bar.onChange = { [weak self] in self?.searchChanged() }
        related.onChange = { [weak self] in
            guard let self, self.related.query == self.bar.query.trimmingCharacters(in: .whitespaces) else { return }
            self.list.answers = self.answers
            self.list.update(self.results, folded: self.folded)
            if !self.answers.isEmpty { self.highlight() }
            self.updateHint()
        }
        (root.help.target, root.help.action) = (self, #selector(showShortcuts))
        bar.onKey = { [weak self] in self?.searchKey($0) }
        list.onMenu = { [weak self] in self?.actions(for: $0) ?? [] }
        list.onMark = { [weak self] in self?.mark($0) ?? false }
        list.onFold = { [weak self] in self?.fold($0) }
        list.onClick = { [weak self] note, beside in guard let self else { return }
            let target = self.store.linked(self.bar.query)
            if !beside { self.startReplacingPage() }
            self.open(note.file, beside: beside)
            self.showReference(to: target)
        }
        root.layoutSubtreeIfNeeded()
        restore()
        watch()
    }

    // MARK: Search

    /// What the list shows for the search: matches on text at once, and related notes once they are known.
    private var results: [Related.Group] {
        let query = bar.query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            return store.groups(in: place, byTopic: isGrouped, order: order)
        }
        if Question.applies(to: query) { return Question.groups(matching: store.listed(bar.query, order: order), answers: answers, in: store) }
        return Related.groups(query, matching: store.listed(bar.query, order: order), answers: related.query == query ? related.answers : [:], ideas: related.query == query ? related.ideas : [:], in: store)
    }

    /// Whether Return can make a note of the search, so that notes can be marked for it to link to.
    private var canMark: Bool { bar.isActive && Search.couldBeTitle(bar.query) && !Question.applies(to: bar.query) && WebPage.address(in: bar.query) == nil && newPane == nil }

    private func mark(_ file: String) -> Bool {
        guard canMark else { return false }
        if let index = list.marked.firstIndex(of: file) { list.marked.remove(at: index) } else { list.marked.append(file) }
        updateHint()
        return true
    }

    /// What notes say in answer to the question in the search.
    private var answers: [String: Question.Answer] { related.query == bar.query.trimmingCharacters(in: .whitespaces) ? related.found : [:] }

    var isGrouped: Bool { groupedPlaces.contains(place) }
    private var showsIndex: Bool { isGrouped && bar.query.allSatisfy(\.isWhitespace) }
    private func fold(named topic: String) -> String { place.rawValue + "/" + topic }
    private var folded: Set<String>? {
        guard showsIndex else { return nil }
        return Set(foldedTopics.filter { $0.hasPrefix(place.rawValue + "/") }.map { String($0.dropFirst(place.rawValue.count + 1)) })
    }

    private func fold(_ topic: String) {
        foldedTopics.formSymmetricDifference([fold(named: topic)])
        list.update(results, folded: folded)
        list.select(focused.noteState == .hidden || !list.notes.contains { $0.file == focused.file } ? nil : focused.file, scrolls: false)
    }

    func refreshList() {
        store.published = publisher?.site.published(in: store) ?? []
        list.published = store.published
        related.search(bar.query) { store.find("", order: .created) }
        let several = list.selectedFiles
        list.answers = answers
        list.show(results, folded: folded)
        list.select(focused.flatMap { $0.noteState == .hidden ? nil : $0.file })
        if several.count > 1, several.allSatisfy({ file in list.notes.contains { $0.file == file } }) { list.select(several) }
        updateHint()
    }

    private func searchChanged() {
        if bar.query.allSatisfy(\.isWhitespace) { list.marked = [] }
        hideLinks()
        related.search(bar.query) { store.find("", order: .created) }
        list.answers = answers
        list.show(results, folded: folded)
        if WebPage.address(in: bar.query) == nil, let match = store.best(for: bar.query, in: list.notes) { browse(to: match.file) } else { list.select(row: nil) }
        highlight()
        updateHint()
    }

    private func updateHint() {
        placeBar.shown = bar.query.allSatisfy(\.isWhitespace) ? place : nil
        let count = "\(list.total) \(list.total == 1 ? "note" : "notes")" + (related.remark.map { "  ·  " + $0 } ?? "")
        if canMark, !list.marked.isEmpty {
            bar.setHint("↩ create, linked to \(Topic.notes(list.marked.count))", isCreate: true)
        } else if canMark, list.selectedRow != nil, Related.isThought(bar.query) {
            bar.setHint("↩ open  ·  ⌥↩ link to it from a new note", isCreate: false)
        } else if bar.isActive, list.selectedRow == nil, WebPage.address(in: bar.query) != nil {
            bar.setHint("↩ open page", isCreate: true)
        } else if bar.isActive, list.selectedRow == nil, Question.applies(to: bar.query), related.state == .searching || !answers.isEmpty {
            bar.setHint(answers.isEmpty ? "looking for answers…" : "↩ open first  ·  \(count)", isCreate: false)
        } else if bar.isActive, list.selectedRow == nil, Search.couldBeTitle(bar.query) {
            bar.setHint("↩ create  ·  \(count)", isCreate: true)
        } else {
            bar.setHint(count, isCreate: false)
        }
    }

    private func searchKey(_ key: SearchBar.Key) {
        switch key {
        case .down: selectNext(nil)
        case .up: selectPrevious(nil)
        case .edit: list.selectedRow == nil && !list.notes.isEmpty ? step(1) : focusEditor()
        case .open: openFromSearch(beside: false)
        case .mark:
            guard let row = list.selectedRow, mark(list.notes[row].file) else { return Beep.play() }
        case .openBeside: openFromSearch(beside: newPane == nil)
        case .escape:
            if cancelNewPane() { return }
            let page = replacing?.web
            if page != nil { putPageBack() } else { stopBrowsing() }
            clearSearch()
            if let page { window.makeFirstResponder(page.page) } else { focusEditor() }
        }
    }

    private func clearSearch() {
        bar.query = ""
        list.marked = []
        refreshList()
        highlight()
    }

    private func openFromSearch(beside: Bool) {
        if canMark, !list.marked.isEmpty {
            let files = list.marked
            guard let (note, caret) = attempt({ try store.create(title: bar.query, linkingTo: files) }) else { return }
            (bar.query, list.marked) = ("", [])
            places["body/" + note.file] = (NSRange(location: caret, length: 0), 0)
            list(note.place)
            open(note.file, beside: beside)
            return refreshList()
        }
        if let row = list.selectedRow { 
            let target = store.linked(bar.query)
            open(list.notes[row].file, beside: beside)
            return showReference(to: target)
        }
        if let url = WebPage.address(in: bar.query) { return openPage(url, beside: beside) }
        if Question.applies(to: bar.query), related.state == .searching || !answers.isEmpty {
            if let first = list.notes.first, !answers.isEmpty { open(first.file, beside: beside); showReference() }
            return
        }
        if Search.couldBeTitle(bar.query) {
            guard let note = attempt({ try store.create(title: bar.query) }) else { return }
            bar.query = ""
            list(note.place)
            open(note.file, beside: beside)
            refreshList()
        } else if let first = list.notes.first {
            open(first.file, beside: beside)
        }
    }

    /// Ends stepping through the list: the note shown now is the one Escape returns to.
    private func keepShown() {
        focused.isBrowsing = false
        if focused.noteState == .peeking { strip.setNote(.shown, for: focused) }
    }

    @objc public func showSearch(_ sender: Any?) {
        hideLinks()
        finishVersions()
        if !bar.isActive, startReplacingPage() {
            // The last search would leave only its own notes to choose from.
            bar.query = ""
            highlight()
        }
        useNotePane()
        saveNow()
        refreshList()
        if !bar.isActive { keepShown() } // Escape returns to the note shown now
        bar.activate()
        related.warm()
        updateHint()
    }

    @objc public func runSavedSearch(_ sender: NSMenuItem) {
        guard let query = sender.representedObject as? String else { return }
        search(query)
    }

    /// Puts a tag in the search and lists the notes that have it.
    func textView(_ view: NoteTextView, search tag: String) { if let place = Place(tag: tag) { show(.place(place)) } else { search(tag) } }

    private func search(_ query: String) {
        finishVersions()
        hideLinks()
        useNotePane()
        saveNow()
        if !bar.isActive { keepShown() }
        bar.query = query
        bar.activate()
        searchChanged()
    }

    @objc public func selectNext(_ sender: Any?) { step(1) }
    @objc public func selectPrevious(_ sender: Any?) { step(-1) }

    private func step(_ offset: Int) {
        guard !list.notes.isEmpty else { return }
        let isListing = versions != nil
        finishVersions(returning: isListing)
        var row = list.selectedRow.map { $0 + offset } ?? 0
        if list.selectedRow == nil, let from = movedFrom, from.file == focused.file, from.place == place { row = offset > 0 ? from.row : from.row - 1 }
        row = min(max(row, 0), list.notes.count - 1)
        browse(to: list.notes[row].file)
    }

    /// Shows a note in the current pane without moving the caret out of the search.
    private func browse(to file: String) {
        useNotePane()
        show(file, in: focused, browsing: true)
        list.select(focused.file)
        updateHint()
        showReference()
    }

    private func highlight() {
        let query = bar.query, target = store.linked(query)
        if Question.applies(to: query) {
            for pane in strip.panes { pane.text.highlight([], and: pane.part == .body ? answers[pane.file].flatMap { NoteStore.place(of: $0, in: pane.text.string) }.map { [$0] } ?? [] : []) }
            return
        }
        let words = query.hasPrefix("[[") || WebPage.address(in: query) != nil ? [] : Search(query).words
        for pane in strip.panes { pane.text.highlight(words, and: target.map { pane !== focused || pane.file == $0.file ? [] : store.links(to: $0, in: pane.text.string) } ?? []) }
    }

    // MARK: Panes

    func addPane(_ file: String, at place: PaneStrip.Place, beside host: PaneView? = nil, part: Part = .body) -> PaneView {
        let pane = PaneView(file: file, textSize: textSize, beside: host, part: part)
        pane.text.delegate = self
        pane.text.owner = self
        pane.text.style.titleOfLink = { [weak self] in self?.store.resolve($0)?.title }
        pane.text.style.images = images
        pane.onBacklinks = { [weak self, weak pane] in 
            guard let self, let pane else { return }
            self.focus(pane)
            self.setBacklinks(isShown: true)
        }
        pane.onPlace = { [weak self, weak pane] in if let self, let pane { self.focus(pane); if pane.part == .points { self.chooseRound(of: pane) } else { self.chooseMove(nil) } } }
        pane.onPublish = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.publishNote(nil) } }
        pane.onLinked = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.toggleLinked(nil) } }
        pane.onGroups = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.toggleGroups(nil) } }
        pane.onFaded = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.toggleFaded(nil) } }
        pane.onWording = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.toggleWording(nil) } }
        pane.onLoose = { [weak self, weak pane] in if let self, let pane { self.showSide(.loose(file: pane.file), of: pane) } }
        pane.onRename = { [weak self, weak pane] title in if let self, let pane { self.rename(pane, to: title) } }
        pane.onOverflow = { [weak self, weak pane] in if let self, let pane { self.focus(pane); self.toggleOverflow(nil) } }
        pane.clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(paneScrolled), name: NSView.boundsDidChangeNotification, object: pane.clip)
        strip.insert(pane, at: place)
        load(pane)
        return pane
    }

    func load(_ pane: PaneView) {
        guard let note = store.note(pane.file) else { return }
        if drafting?.pane === pane { endDrafting() }
        let content = note.page[pane.part]
        pane.text.style.used = pane.part == .points ? note.page.body.numbers : nil
        updateHeader(of: pane)
        updateMarks(of: pane)
        updateLabels(of: pane)
        updateThoughts(in: pane, restyles: false)
        pane.text.show(content)
        resetSide(of: pane)
        let place = places[placeKey(pane)]
        let start = pane.part == .overflow ? content.length : Markdown.bodyStart(of: content.text)
        let caret = place?.caret ?? NSRange(location: start, length: 0)
        pane.text.setSelectedRange(NSMaxRange(caret) <= content.length ? caret : NSRange(location: content.length, length: 0))
        pane.scrollOffset = place?.scroll ?? 0
        pane.text.matchTypingToLine()
        if !bar.query.isEmpty { highlight() }
        if let overflow = overflow(of: pane), overflow.file != pane.file {
            keepPlace(of: overflow)
            overflow.file = pane.file
            load(overflow)
        }
        syncPoints(of: pane)
    }

    private func updateHeader(of pane: PaneView) {
        guard let note = store.note(pane.file) else { return }
        pane.setTitle(pane.part == .overflow ? "Overflow" : pane.part == .points ? Self.name(ofRound: note.page.showing) : note.title)
        pane.setPlace(pane.part == .points ? (note.page.rounds.count > 1 ? "\(note.page.showing + 1) of \(note.page.rounds.count)" : "") : note.place.title)
        let overflow = note.page.overflow.text
        pane.setOverflow(words: overflow.isEmpty ? 0 : overflow.split(whereSeparator: \.isWhitespace).count)
    }

    /// The labels above a note that depend on other notes or on the website. They change when notes are saved, not with every key.
    func updateLabels(of pane: PaneView) {
        guard pane.part == .body else { return }
        pane.setUnpublished(publisher?.site.isCurrent(pane.file, from: store) == false)
        pane.setBacklinks(notes: store.backlinks(to: pane.file).count)
        pane.setLinked(notes: store.linked(with: pane.file).count)
        updateWordingLabel(of: pane)
    }

    func updateWordingLabel(of pane: PaneView) {
        pane.setWording(pane.side?.mode == .wording ? "Hide old wording" : otherWording(of: pane) == nil ? "" : "Show old wording")
    }

    func sourceOfWriting(in pane: PaneView) -> Int? { writing?.pane === pane ? writing?.passage.writing?.source : nil }

    /// Links and pictures in the old wording look as in the note.
    func prepare(_ view: NoteTextView) {
        view.style.titleOfLink = { [weak self] in self?.store.resolve($0)?.title }
        view.style.images = images
    }

    private func placeKey(_ pane: PaneView) -> String { pane.part.rawValue + "/" + pane.file }
    func keepPlace(of pane: PaneView) { places[placeKey(pane)] = (pane.text.selectedRange(), pane.scrollOffset) }

    private func overflow(of pane: PaneView) -> PaneView? { strip.panes.first { $0.host === pane && $0.part == .overflow } }

    /// Searching, stepping and renaming concern the note, so they move from its overflow to the note's own pane.
    private func useNotePane() {
        guard let host = focused.host else { return }
        let hadCaret = window.firstResponder === focused.text
        focused = host
        strip.focus(host)
        if hadCaret { focus(host) }
    }

    private func show(_ file: String, in pane: PaneView, browsing: Bool) {
        let wasBrowsing = pane.isBrowsing
        if pane.noteState != .shown { strip.setNote(browsing ? .peeking : .shown, for: pane) }
        guard pane.file != file else { if !browsing { pane.isBrowsing = false }; return }
        pane.isBrowsing = browsing
        leave(pane)
        if wasBrowsing { pane.visited[pane.position] = file } else {
            pane.visited = pane.visited.prefix(pane.position + 1) + [file]
            pane.position += 1
        }
        pane.file = file
        load(pane)
        remember()
    }

    /// Opens a note and puts the caret in it.
    func open(_ file: String, beside: Bool) {
        if replacing != nil {
            if beside { putPageBack() } else { dropPage() }
        } else if beside {
            if bar.isActive { stopBrowsing() }
            if let open = strip.panes.first(where: { $0.file == file && $0.part == .body && $0.noteState != .hidden && $0 !== focused }) { return focus(open) }
            return focus(addPane(file, at: .column(after: focused.host ?? focused)))
        }
        useNotePane()
        show(file, in: focused, browsing: false)
        focus(focused)
    }

    /// Shows a new essay in the pane in use, with its points on the left and the caret where the writing goes.
    func showDraft(_ file: String) {
        open(file, beside: false)
        list(.essays)
        clearSearch()
        focused.text.setSelectedRange(NSRange(location: Markdown.bodyStart(of: focused.text.string), length: 0))
    }

    // MARK: A note in place of a web page

    /// Starts choosing the note that takes the place of the web page in use. A page beside a note gets a pane of its own until then, so that the note stays.
    @discardableResult
    private func startReplacingPage() -> Bool {
        guard replacing == nil, let web = focused.web, web.hasFocus, web.publishBar == nil else { return false }
        replacePage(web)
        return true
    }

    private func replacePage(_ web: WebPane) {
        if focused.noteState == .peeking { stopBrowsing() }
        let host: PaneView? = focused.noteState == .shown ? focused : nil
        if let host {
            let pane = addPane(store.createDraft().file, at: strip.sharesColumn(host) ? .left(of: host) : .before(host))
            strip.detachPage(of: host, to: pane)
            focused = pane
        }
        focused.isReplacingPage = true
        replacing = (focused, web, host)
        strip.focus(focused)
        bar.isForPage = true
    }

    /// The note chosen stays, and the page goes.
    private func dropPage() {
        guard let pane = replacing?.pane else { return }
        endReplacing()
        strip.setNote(.shown, for: pane)
        strip.setWeb(nil, for: pane)
    }

    /// No note was chosen, so everything is as it was.
    private func putPageBack() {
        guard let (pane, _, host) = replacing else { return }
        endReplacing()
        stopBrowsing(in: pane)
        guard let host else { return }
        strip.attachPage(of: pane, to: host)
        if focused === pane { focused = host }
        leave(pane)
        strip.remove(pane)
        updateMarks(of: host)
    }

    private func endReplacing() {
        replacing?.pane.isReplacingPage = false
        replacing = nil
        bar.isForPage = false
    }

    /// Puts back the note that was in the current pane before the search showed others there.
    private func stopBrowsing(in pane: PaneView? = nil) {
        let pane: PaneView = pane ?? focused
        if pane.noteState == .peeking { strip.setNote(.hidden, for: pane) }
        guard pane.isBrowsing, pane.position > 0 else { return }
        pane.isBrowsing = false
        guard store.note(pane.visited[pane.position - 1]) != nil else { return }
        leave(pane)
        pane.visited.removeLast()
        pane.position -= 1
        pane.file = pane.visited[pane.position]
        load(pane)
    }

    func focus(_ pane: PaneView) {
        if pane.noteState == .hidden, let web = pane.web { window.makeFirstResponder(web.page); return }
        if window.firstResponder !== pane.text { window.makeFirstResponder(pane.text) } else { textViewDidFocus(pane.text) }
    }

    private func focusEditor() {
        focused.isBrowsing = false
        focus(focused)
    }

    /// Finishes with a note before its pane shows something else or closes.
    private func leave(_ pane: PaneView) {
        if pane === focused { closeQuestion() }
        finishVersions()
        keepPlace(of: pane)
        saveNow()
        let isElsewhere = strip.panes.contains { $0 !== pane && $0.part == .body && $0.file == pane.file }
        guard pane.part == .body, !isElsewhere else { return }
        store.finishDraft(pane.file)
        if store.discardUnusedDraft(pane.file) { syncPanes(); _ = attempt { try store.save() } }
    }

    @objc public func closePane(_ sender: Any?) {
        hideLinks()
        putPageBack()
        if cancelNewPane() { return }
        if versions != nil { return finishVersions(returning: true) }
        if focused.side?.hasFocus == true { return closeSide(of: focused) }
        let closing: PaneView = focused
        if closing.web != nil, closing.web?.hasFocus == true || strip.panes.filter({ $0.part == .body }).count == 1 {
            // A pane opened only for the page goes away with it.
            let isEmpty = closing.noteState == .hidden && store.note(closing.file)?.isEmptyDraft == true && strip.panes.contains { $0.part == .body && $0 !== closing }
            if !isEmpty {
                strip.setNote(.shown, for: closing)
                focus(closing)
                strip.setWeb(nil, for: closing)
                refreshList()
                return remember()
            }
        }
        if let host = closing.host {
            if closing.part == .points { hiddenPoints.insert(closing.file) }
            focus(host)
        } else {
            let others = strip.panes.filter { $0.part == .body && $0 !== closing }
            guard let index = strip.panes.firstIndex(of: closing), !others.isEmpty else { return window.performClose(sender) }
            // Stay in the column when it has another pane.
            let column = strip.columns.first { $0.contains(closing) } ?? []
            let near = column.count > 1 ? others.filter(column.contains) : others
            focus(near.last { strip.panes.firstIndex(of: $0)! < index } ?? near[0])
            for side in strip.panes where side.host === closing { leave(side); strip.remove(side) }
        }
        leave(closing)
        strip.remove(closing)
        refreshList()
        remember()
    }

    enum Direction { case left, right, up, down }

    /// At the end of the row, these open a new pane.
    @objc public func focusNextPane(_ sender: Any?) { if !move(.right) { openNewPane(at: .column(after: nil)) } }
    @objc public func focusPreviousPane(_ sender: Any?) { if !move(.left) { openNewPane(at: .first) } }

    @objc public func moveLeft(_ sender: Any?) { move(.left) }
    @objc public func moveRight(_ sender: Any?) { move(.right) }
    @objc public func moveUp(_ sender: Any?) { move(.up) }
    @objc public func moveDown(_ sender: Any?) { move(.down) }

    @objc public func splitBeside(_ sender: Any?) {
        split(at: .column(after: focused.host ?? focused))
    }

    @objc public func splitBelow(_ sender: Any?) {
        putPageBack()
        let pane: PaneView = focused.host ?? focused, isPage = focused.web?.hasFocus == true
        guard strip.canSplit(pane, page: isPage) else { return Beep.play() }
        let side = strip.side(of: pane, page: isPage)
        split(at: .below(pane), under: side, page: isPage)
        remember()
    }

    /// Opens another pane on the note in this one, at the same place in it, or on the page when only a page is shown.
    private func split(at place: PaneStrip.Place, under side: PaneStrip.Side? = nil, page: Bool = false) {
        guard newPane == nil else { return Beep.play() }
        putPageBack()
        hideLinks()
        finishVersions()
        useNotePane()
        if bar.isActive { keepShown() }
        saveNow()
        let origin: PaneView = focused
        if origin.noteState == .hidden || page, let url = origin.web?.url {
            let pane = addPane(store.createDraft().file, at: place)
            strip.put(pane, under: side)
            focused = pane
            showWeb(url, in: pane)
            strip.setNote(.hidden, for: pane)
            updateMarks(of: pane)
            if let web = pane.web { window.makeFirstResponder(web.page) }
        } else {
            keepPlace(of: origin)
            let pane = addPane(origin.file, at: place)
            strip.put(pane, under: side)
            focus(pane)
        }
        remember()
    }

    /// Moves to the nearest note or page in a direction. Returns false when there is none.
    @discardableResult
    private func move(_ direction: Direction) -> Bool {
        let stops: [(place: NSRect, view: NSView)] = strip.panes.flatMap { pane -> [(NSRect, NSView)] in
            let web = pane.web.flatMap { $0.isHidden ? nil : ($0.frame, $0.page as NSView) }, side = pane.side.map { ($0.frame, $0 as NSView) }
            return pane.isHidden ? [web].compactMap { $0 } : [web, (pane.frame, pane.text), side].compactMap { $0 }
        }
        let current: NSView = focused.side.flatMap { $0.hasFocus ? $0 : nil } ?? focused.web.flatMap { $0.hasFocus || focused.isHidden ? $0.page : nil } ?? focused.text
        guard let from = stops.first(where: { $0.view === current })?.place else { return false }
        /// How far away a place is, and how much of it is level with this one. Places that are not level do not count.
        func rank(_ to: NSRect) -> (CGFloat, CGFloat)? {
            let across = min(from.maxX, to.maxX) - max(from.minX, to.minX), along = min(from.maxY, to.maxY) - max(from.minY, to.minY)
            let (distance, level) = switch direction {
            case .left: (from.minX - to.maxX, along)
            case .right: (to.minX - from.maxX, along)
            case .up: (from.minY - to.maxY, across)
            case .down: (to.minY - from.maxY, across)
            }
            return distance > -1 && level > 1 ? (distance, -level) : nil
        }
        let found = stops.compactMap { stop in rank(stop.place).map { (rank: $0, view: stop.view) } }
        guard let next = found.min(by: { $0.rank < $1.rank })?.view else { return false }
        if let pane = strip.panes.first(where: { $0.text === next }) { focus(pane) } else if let side = next as? SidePanel { side.activate() } else { window.makeFirstResponder(next) }
        return true
    }

    /// Opens an empty pane, and puts the caret in the search to choose its note.
    private func openNewPane(at place: PaneStrip.Place) {
        guard newPane == nil else { return }
        putPageBack()
        hideLinks()
        finishVersions()
        if bar.isActive { stopBrowsing() }
        useNotePane()
        saveNow()
        let origin: PaneView = focused
        let pane = addPane(store.createDraft().file, at: place)
        newPane = (pane, origin)
        focused = pane
        strip.focus(pane)
        bar.query = ""
        highlight()
        showSearch(nil)
    }

    /// Closes a new pane that no note was chosen for, and goes back to the pane used before.
    private func cancelNewPane() -> Bool {
        guard let (pane, origin) = newPane else { return false }
        newPane = nil
        focus(strip.panes.contains(origin) ? origin : strip.panes.first { $0 !== pane && $0.part == .body } ?? origin)
        leave(pane)
        strip.remove(pane)
        clearSearch()
        remember()
        return true
    }

    /// Writing in any pane ends the choice of a note. A new pane left empty goes away.
    private func settleNewPane(with pane: PaneView) {
        guard let opened = newPane?.pane else { return }
        newPane = nil
        opened.isBrowsing = false
        guard opened !== pane, store.note(opened.file)?.isEmptyDraft == true else { return }
        leave(opened)
        strip.remove(opened)
    }

    private func visit(_ file: String) {
        guard recent.first != file, store.note(file)?.isEmptyDraft == false else { return }
        recent = Array(([file] + recent.filter { $0 != file }).prefix(50))
    }

    private(set) var switcher: NoteSwitcher?

    /// Lists the notes visited last, with the one before this selected, and finds any note by typing.
    @objc public func showRecent(_ sender: Any?) {
        if let switcher { return switcher.step(1) }
        closeShortcuts(returnsFocus: true)
        palette?.onClose?(nil, true)
        topicPicker?.onClose?(nil, true)
        placePicker?.onClose?(nil, true)
        finishVersions(returning: versions != nil)
        hideLinks()
        let current = focused.noteState == .hidden ? nil : focused.file, page = focused.web.flatMap { $0.hasFocus && $0.publishBar == nil ? $0 : nil }
        if !bar.isActive, let current { visit(current) } // also one he stepped to and stayed at
        let others = recent.filter { $0 != current && store.note($0) != nil }.prefix(9)
        let event = NSApp.currentEvent, isHeld = event?.type == .keyDown && event?.modifierFlags.contains(.command) == true
        func choice(_ note: Note) -> NoteSwitcher.Choice { (note.file, .init(title: note.title.isEmpty ? "Untitled" : note.title, detail: note.place.title)) }
        let box = NoteSwitcher(recent: ((current.map { [$0] } ?? []) + others).compactMap(store.note).map(choice), first: current == nil || others.isEmpty ? 0 : 1, isHeld: isHeld) { [weak self] query in
            guard let self else { return [] }
            return self.store.going(to: query, recent: self.recent).prefix(10).map(choice)
        }
        let wasSearching = bar.isActive, before = window.firstResponder
        box.onClose = { [weak self] file, returnsFocus in
            guard let self, let box = self.switcher else { return }
            box.onClose = nil
            self.switcher = nil
            if let file, self.store.note(file) != nil {
                if file == current, !wasSearching, page == nil { self.focus(self.focused) } else { self.returnTo(file, replacing: page) }
            } else if returnsFocus { if wasSearching { self.bar.activate() } else { self.window.makeFirstResponder(before) } }
            box.removeFromSuperview()
        }
        switcher = box
        root.addSubview(box)
        box.frame = root.bounds
        box.autoresizingMask = [.width, .height]
        box.activate()
    }

    /// Goes to the pane that shows the note, or opens it in this one. From a web page it always takes that page's place.
    private func returnTo(_ file: String, replacing page: WebPane?) {
        if let page { replacePage(page) } else if replacing == nil { if bar.isActive { stopBrowsing() } else { keepShown() } }
        if replacing == nil, let shown = strip.panes.first(where: { $0.file == file && $0.part == .body && $0.noteState == .shown }) { return focus(shown) }
        open(file, beside: false)
        if bar.query.hasPrefix("[[") { searchForPane() }
        list.select(file)
    }

    @objc public func goBack(_ sender: Any?) { go(-1) }
    @objc public func goForward(_ sender: Any?) { go(1) }

    private func go(_ offset: Int) {
        if let web = focused.web, web.hasFocus || focused.noteState == .hidden {
            if offset < 0 { web.goBack() } else { web.web.goForward() }
            return
        }
        finishVersions(returning: versions != nil)
        useNotePane()
        let pane: PaneView = focused
        var position = pane.position + offset
        while pane.visited.indices.contains(position), store.note(pane.visited[position]) == nil || pane.visited[position] == pane.file { position += offset }
        guard pane.visited.indices.contains(position) else { return }
        let file = pane.visited[position]
        leave(pane)
        pane.isBrowsing = false
        pane.position = position
        pane.file = file
        load(pane)
        if bar.query.hasPrefix("[[") { searchForPane() }
        list.select(file)
        remember()
    }

    // MARK: Backlinks

    /// Lists the notes that link to this note, as a search for its link does in The Archive. Again ends that search. The caret stays in the note.
    @objc public func toggleBacklinks(_ sender: Any?) { setBacklinks(isShown: !showsBacklinks(of: focused)) }

    private func showsBacklinks(of pane: PaneView) -> Bool { root.showsList && !bar.query.isEmpty && bar.query == backlinksQuery(of: pane) }

    private func setBacklinks(isShown: Bool) {
        hideLinks()
        finishVersions(returning: versions != nil)
        useNotePane()
        if bar.isActive || focused.isBrowsing { keepShown(); focusEditor() }
        saveNow()
        guard let query = backlinksQuery else { return Beep.play() }
        guard isShown else { return clearSearch() }
        bar.query = query
        if !root.showsList { toggleList(nil) }
        refreshList()
        highlight()
    }

    /// Makes the search show the note in the pane just gone to, and the notes that link to it. A page alone, or a note not yet written, shows all notes.
    private func searchForPane() {
        bar.query = focused.noteState == .hidden ? "" : backlinksQuery ?? ""
        refreshList()
        highlight()
    }

    /// The search that lists the notes linking to the note in use.
    private var backlinksQuery: String? { backlinksQuery(of: focused) }

    private func backlinksQuery(of pane: PaneView) -> String? {
        store.note((pane.host ?? pane).file).flatMap { $0.isEmptyDraft ? nil : "[[\(store.linkTarget(for: $0))]]" }
    }

    /// When the list shows the notes that link to a note, points out where this one does.
    private func showReference(to target: Note? = nil) {
        guard focused.part == .body else { return }
        let text = focused.text, found: NSRange?
        if let answer = answers[focused.file] { found = NoteStore.place(of: answer, in: text.string) }
        else if let target = target ?? store.linked(bar.query), focused.file != target.file { found = store.links(to: target, in: text.string).first }
        else { found = nil }
        guard let link = found else { return }
        text.setSelectedRange(NSRange(location: NSMaxRange(link), length: 0))
        focused.scrollOffset = focused.scrollOffset // lays the text out
        if let place = text.frame(of: link), place.minY < text.visibleRect.minY + 24 || place.maxY > text.visibleRect.maxY - 24 { focused.scrollOffset = place.minY - focused.clip.bounds.height / 3 }
        text.showFindIndicator(for: link)
    }

    // MARK: Links from other apps

    /// The note in use, for other apps.
    public var current: (title: String, link: URL)? {
        guard focused != nil, focused.noteState != .hidden, let note = store.note(focused.file), let link = store.appLink(for: note.file) else { return nil }
        return (note.title, link)
    }

    @objc public func copyAppLink(_ sender: Any?) {
        saveNow()
        guard let link = current?.link else { return Beep.play() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
    }

    public func open(_ link: URL) {
        window.makeKeyAndOrderFront(nil)
        if link.host() == "new" { return newNote(nil) }
        if store.note(for: link) == nil { store.reload(keeping: Set(strip.panes.map(\.file))) }
        if let note = store.note(for: link) {
            finishVersions()
            if bar.isActive { stopBrowsing() }
            clearSearch()
            return open(note.file, beside: false)
        }
        let alert = NSAlert()
        alert.messageText = "This note isn’t in your notes folder"
        alert.informativeText = "It may have been deleted or moved."
        alert.beginSheetModal(for: window)
    }

    // MARK: Web pages

    /// Opens a page by itself. The pane keeps its note, which comes back when the page is closed.
    func openPage(_ url: URL, beside: Bool = false) {
        if !beside, let web = replacing?.web {
            putPageBack()
            clearSearch()
            web.load(url)
            window.makeFirstResponder(web.page)
            return remember()
        }
        putPageBack()
        stopBrowsing()
        useNotePane()
        let pane: PaneView = beside ? addPane(store.createDraft().file, at: .column(after: focused)) : focused
        focused = pane
        showWeb(url, in: pane)
        strip.setNote(.hidden, for: pane)
        updateMarks(of: pane)
        bar.query = ""
        refreshList()
        highlight()
        if let web = pane.web { window.makeFirstResponder(web.page) }
        remember()
    }

    /// The note about the page a pane shows.
    private func companion(of web: WebPane) -> Note? { web.addresses.lazy.compactMap { self.store.note(about: $0) }.first }

    private func isAbout(_ web: WebPane, _ note: Note) -> Bool {
        WebPage.address(ofNote: note.text).map { address in web.addresses.contains { WebPage.key($0) == WebPage.key(address) } } ?? false
    }

    /// Shows the note about the page beside it. A new note gets a file once something is written in it.
    func showCompanion(in pane: PaneView) {
        guard let web = pane.web else { return }
        if let note = store.note(pane.file), isAbout(web, note) { strip.setNote(.shown, for: pane) } else if let note = companion(of: web) {
            show(note.file, in: pane, browsing: false)
        } else {
            let url = web.url, title = web.noteTitle
            show(pageDraft(url, title: title ?? "").file, in: pane, browsing: false)
            if title == nil { nameNote(in: pane, about: url) }
        }
        updateMarks(of: pane)
        focus(pane)
        remember()
    }

    private func pageDraft(_ url: URL, title: String = "") -> Note {
        let note = store.createDraft(title: title, tag: WebPage.plain(url) + "\n\n", in: .reading)
        places["body/" + note.file] = (NSRange(location: store.lineAtEnd(of: note.file).place, length: 0), 0)
        return note
    }

    private func showWeb(_ url: URL, in pane: PaneView, isNew: Bool = false) {
        if !isNew, let open = pane.web, open.publishBar == nil { return open.load(url) }
        let web = WebPane(url: url)
        web.onFocus = { [weak self, weak pane] in if let self, let pane { self.sideDidFocus(pane) } }
        web.onChange = { [weak self, weak pane] in if let self, let pane { self.updateMarks(of: pane); self.remember() } }
        web.onWrite = { [weak self, weak pane] typed, quote in if let self, let pane { self.write(typed, about: quote, in: pane) } }
        web.onNote = { [weak self, weak pane] in if let self, let pane { self.focused = pane; self.showCompanion(in: pane); self.searchForPane() } }
        if focused?.part == .points, focused.host === pane { focus(pane) } // the page hides the points
        strip.setWeb(web, for: pane)
    }

    /// Shows what publishing the note in a pane would make, beside it. The keyboard stays with the note.
    /// Shows a page beside a note, as the preview does.
    func openPageBeside(_ url: URL, of pane: PaneView) { showWeb(url, in: pane, isNew: true) }

    func showPreview(_ bar: PublishBar, in pane: PaneView) {
        if pane.side != nil { closeSide(of: pane) } // the panel takes the place of a page, and would hide the preview
        if let open = pane.web, open.publishBar === bar { return open.load(bar.preview.page) }
        showWeb(bar.preview.page, in: pane, isNew: true)
        pane.web?.publishBar = bar
        remember()
    }

    func closePreview(in pane: PaneView) {
        guard pane.web?.publishBar != nil else { return }
        focus(pane)
        strip.setWeb(nil, for: pane)
        remember()
    }

    /// Names a new note after its page once the page has loaded.
    private func nameNote(in pane: PaneView, about url: URL) {
        let draft = pane.file
        pane.web?.onTitle = { [weak self, weak pane] title in
            guard let self, let pane, let web = pane.web else { return }
            web.onTitle = nil
            guard pane.file == draft, web.addresses.contains(where: { WebPage.key($0) == WebPage.key(url) }), let note = self.store.note(draft) else { return }
            if note.isEmptyDraft {
                let caretWasHere = self.window.firstResponder === pane.text
                self.show(self.pageDraft(url, title: title).file, in: pane, browsing: false)
                if caretWasHere { self.focus(pane) }
            } else if note.text.hasPrefix("# \n") { // writing started before the page had a title
                let old = pane.file
                if let new = self.attempt({ try self.store.type(old, replacing: NSRange(location: 2, length: 0), with: title) }) { self.changed(old, to: new) }
            }
        }
    }

    /// The page beside a note got the keyboard.
    private func sideDidFocus(_ pane: PaneView) {
        putPageBack()
        finishVersions()
        let isOther = (focused.host ?? focused) !== pane
        if focused !== pane { hideLinks(); saveNow() }
        focused = pane
        settleNewPane(with: pane)
        strip.focus(pane)
        if isOther { searchForPane() }
        list.select(pane.noteState == .hidden ? nil : pane.file)
        updateHint()
        remember()
    }

    func updateMarks(of pane: PaneView) {
        guard let web = pane.web, web.publishBar == nil, pane.part == .body else { return }
        let shown = pane.noteState == .hidden ? nil : store.note(pane.file)
        let about = shown.map { isAbout(web, $0) } == true ? shown : companion(of: web)
        web.mark((shown ?? about)?.quotes(from: web.addresses) ?? [])
        web.offerNote(shown != nil && shown?.file == about?.file ? nil : about == nil ? "Write a note" : "Show your note")
    }

    func nextSession() -> Int { sessionCount += 1; return sessionCount }

    /// Links to the page a note is about, or to a quoted passage, open beside the note. Others open in the browser.
    func textView(_ view: NoteTextView, openWeb url: URL) {
        guard let pane = strip.panes.first(where: { $0.text === view }), belongs(url, to: pane) else { NSWorkspace.shared.open(url); return }
        openPage(url, with: pane)
    }

    /// Whether the note in a pane is about this page, or quotes it.
    private func belongs(_ url: URL, to pane: PaneView) -> Bool {
        guard pane.part == .body, let note = store.note(pane.file) else { return false }
        return url.absoluteString.contains("#:~:text=") || WebPage.address(ofNote: note.text).map(WebPage.plain) == WebPage.plain(url)
    }

    func textView(_ view: NoteTextView, putPage url: URL) -> Bool {
        let selection = view.selectedRange()
        guard let pane = strip.panes.first(where: { $0.text === view }),
              let link = Links.all(in: view.string).first(where: { NSEqualRanges($0.range, selection) }) ?? (selection.length == 0 ? Links.at(caret: selection.location, in: view.string) : nil) else { return false }
        commit(pane)
        let known = store.resolve(link.target)
        if known == nil, store.note(about: url) != nil {
            linkPage(url, replacing: NSRange(location: link.range.location + 2, length: link.range.length - 2), in: view)
            toast.show("You already have a note about this page")
            return true
        }
        if let known { guard WebPage.adding(url, to: known.text) != nil else { return false } } else if !Search.couldBeTitle(link.target) { return false }
        guard let note = known ?? attempt({ try store.create(title: link.target, in: .reading) }) else { return false }
        startReading(url, in: note)
        return true
    }

    /// Finishes a link to a page's address with the name of the note about that page, and opens both. A new note has a passing name until the page gives its title.
    private func linkPage(_ url: URL, replacing range: NSRange, in view: NoteTextView) {
        var name = "Page on " + (url.host() ?? "the web"), count = 1
        let known = store.note(about: url)
        while known == nil, store.titled(name) != nil { count += 1; name = "Page on \(url.host() ?? "the web") \(count)" }
        guard let note = known ?? attempt({ try store.create(title: name, in: .reading) }) else { return }
        let target = store.linkTarget(for: note)
        view.replace(range, with: target + "]]")
        view.setSelectedRange(NSRange(location: range.location + (target as NSString).length + 2, length: 0))
        let web = startReading(url, in: note)
        guard known == nil, let web else { return }
        func use(_ title: String) {
            guard let note = store.note(about: url), note.title == name else { return }
            if let new = attempt({ try store.rename(note.file, to: title) }) ?? nil { moved(note.file, to: new) }
            _ = attempt { try store.save() }
        }
        if let title = web.noteTitle { return use(title) }
        web.onTitle = { [weak web] title in web?.onTitle = nil; use(title) }
    }

    /// Puts a page's address in a note, saves it, and opens the page with the note beside it, next to the note in use.
    @discardableResult private func startReading(_ url: URL, in note: Note) -> WebPane? {
        if let text = WebPage.adding(url, to: note.text), text != note.text, let new = attempt({ try store.update(note.file, text: text) }) { changed(note.file, to: new) }
        saveNow()
        guard let note = store.note(note.file) else { return nil }
        let pane: PaneView
        if let open = strip.panes.first(where: { $0.file == note.file && $0.part == .body && $0.noteState != .hidden }) { pane = open } else {
            let end = store.lineAtEnd(of: note.file)
            places["body/" + note.file] = (NSRange(location: end.needsRoom ? Place.writingEnd(of: note.text) : end.place, length: 0), 0)
            pane = addPane(note.file, at: .column(after: focused.host ?? focused))
        }
        focus(pane)
        if pane.web.map({ WebPage.key($0.url) }) != WebPage.key(url) { showWeb(url, in: pane) }
        updateMarks(of: pane)
        remember()
        return pane.web
    }

    private func openPage(_ url: URL, with pane: PaneView) {
        focus(pane)
        showWeb(url, in: pane)
        remember()
    }

    // MARK: New notes and links

    @objc public func newNote(_ sender: Any?) {
        finishVersions()
        saveNow()
        bar.query = ""
        open(store.createDraft().file, beside: false)
        list(.journal)
        refreshList()
    }

    /// Opens the link at the caret in a pane beside this one.
    @objc public func openBeside(_ sender: Any?) {
        if bar.isActive { return searchKey(.openBeside) }
        if focused.web?.hasFocus == true { showCompanion(in: focused); return startLine(in: focused) }
        finishVersions(returning: versions != nil)
        if !linkCard.isHidden { return acceptLink(beside: true) }
        if let link = linkAtCaret { return textView(focused.text, openLink: link.target, beside: true) }
        if focused.part == .points { return writeFromPoints() }
        if let url = webLinkAtCaret { return openInside(url) }
        Beep.play()
    }

    /// Opens the link at the caret in this pane, or the note chosen in the search or the `[[` list.
    @objc public func openHere(_ sender: Any?) {
        if bar.isActive { return searchKey(.open) }
        finishVersions(returning: versions != nil)
        if !linkCard.isHidden { return acceptLink(beside: false, opens: true) }
        if linkAtCaret == nil, let url = webLinkAtCaret { return openPage(url) }
        openLink(sender)
    }

    /// The website linked at the caret, which may also be directly after the link.
    private var webLinkAtCaret: URL? {
        let view = focused.text, caret = view.selectedRange().location
        return view.webLink(at: caret) ?? (caret > 0 ? view.webLink(at: caret - 1) : nil)
    }

    private var linkAtCaret: Link? {
        let view = focused.text
        let selection = view.selectedRange()
        return Links.all(in: view.string).first { NSEqualRanges($0.range, selection) }
            ?? (selection.length == 0 ? Links.at(caret: selection.location, in: view.string) : nil)
    }

    @objc public func openLink(_ sender: Any?) {
        guard !bar.isActive else { return Beep.play() }
        let view = focused.text, caret = view.selectedRange().location
        if let link = linkAtCaret { return textView(view, openLink: link.target, beside: false) }
        // The caret may also be directly after a link.
        func atCaret<T>(_ find: (Int) -> T?) -> T? { find(caret) ?? (caret > 0 ? find(caret - 1) : nil) }
        if let url = webLinkAtCaret { return openInside(url) }
        guard let tag = atCaret({ MarkdownStyle.tag(at: $0, in: view.string) }) else { return Beep.play() }
        search(tag)
    }

    /// Opens a website in this window, beside the note that links to it.
    private func openInside(_ url: URL) {
        if belongs(url, to: focused) { return openPage(url, with: focused) }
        if let open = strip.panes.first(where: { $0.web.map { WebPage.plain($0.url) == WebPage.plain(url) } ?? false }), let web = open.web {
            focused = open.host ?? open
            window.makeFirstResponder(web.page)
            return
        }
        openPage(url, beside: true)
    }

    func textView(_ view: NoteTextView, openLink target: String, beside: Bool) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        focus(pane)
        // An old ID link whose note is in another folder does not make a note named after a number.
        let isID = target.count == 12 && target.allSatisfy(\.isNumber), known = store.resolve(target)
        if known == nil, let url = WebPage.address(inLink: target), let link = Links.all(in: view.string).first(where: { $0.target == target }) {
            return linkPage(url, replacing: NSRange(location: link.range.location + 2, length: link.range.length - 2), in: view)
        }
        guard let note = known ?? (!isID && Search.couldBeTitle(target) ? attempt { try store.create(title: target) } : nil) else { return Beep.play() }
        open(note.file, beside: beside)
        if !beside {
            // As in The Archive, the list then shows the note and everything that links to it.
            bar.query = "[[\(store.linkTarget(for: note))]]"
            refreshList()
            highlight()
        }
    }

    @objc public func nextLink(_ sender: Any?) { goToLink(forward: true) }
    @objc public func previousLink(_ sender: Any?) { goToLink(forward: false) }

    private func goToLink(forward: Bool) {
        if window.firstResponder !== focused.text { focusEditor() } // so that the link can be opened next
        focused.text.selectLink(forward: forward)
    }

    // MARK: Places

    @objc public func showPlace(_ sender: NSMenuItem) {
        if let place = (sender.representedObject as? String).flatMap(Listing.init(rawValue:)) { show(place) }
    }

    /// Lists the notes of this place under their topics, or plainly again. During a search it goes back to the place, grouped.
    @objc public func toggleGrouping(_ sender: Any?) {
        if showsIndex { groupedPlaces.remove(place) } else { groupedPlaces.insert(place) }
        show(place)
    }

    /// Lists the place a new note is in. All notes have it already.
    private func list(_ new: Place) { if place != .all { place = .place(new) } }

    private func show(_ place: Listing) {
        hideLinks()
        finishVersions(returning: versions != nil)
        saveNow()
        self.place = place
        if !root.showsList { toggleList(nil) }
        clearSearch()
    }

    private(set) var placePicker: PlacePicker?

    /// Asks where the note goes, or the notes selected in the list.
    @objc public func chooseMove(_ sender: Any?) {
        let isStepping = focused.isBrowsing // giving the keyboard back to the note ends it
        finishVersions(returning: versions != nil)
        useNotePane()
        saveNow()
        hideLinks()
        closeShortcuts(returnsFocus: true)
        topicPicker?.onClose?(nil, true)
        placePicker?.onClose?(nil, true)
        let several = list.selectedFiles, files = several.count > 1 ? several : [focused.file]
        guard let note = store.note(files[0]) else { return Beep.play() }
        let title = files.count > 1 ? "Move \(files.count) notes to" : "Move “\(note.title.isEmpty || note.isEmptyDraft ? "this note" : note.title)” to"
        let picker = PlacePicker(moving: title, from: files.count > 1 ? nil : note.place), wasSearching = bar.isActive, before = window.firstResponder
        picker.onClose = { [weak self] place, returnsFocus in
            guard let self else { return }
            self.placePicker?.onClose = nil
            self.placePicker?.removeFromSuperview()
            self.placePicker = nil
            if returnsFocus { if wasSearching { self.bar.activate() } else { self.window.makeFirstResponder(before) } }
            if let place { self.move(files, to: place, isStepping: isStepping) }
        }
        placePicker = picker
        picker.frame = root.bounds
        picker.autoresizingMask = [.width, .height]
        root.addSubview(picker)
        window.makeFirstResponder(picker)
    }

    /// The list stays at the same place. While stepping through it, the next note is shown, so that several can be moved in a row.
    func move(_ files: [String], to place: Place, isStepping: Bool = false) {
        finishVersions(returning: versions != nil)
        saveNow() // what was typed is saved first, with its own date
        let row = list.selectedRow, file = focused.file, isStepping = (isStepping || focused.isBrowsing) && files == [file]
        let from = files.compactMap { store.note($0) }.filter { $0.place != place }.map { (file: $0.file, from: $0.place) }
        guard !from.isEmpty else { return files.contains { store.note($0) != nil } ? toast.show("Already in \(place.title)") : Beep.play() }
        let done = put(from.map { ($0.file, place) })
        moves.append((zip(done, from).map { ($0, $1.from) }, isStepping))
        if let row, files.contains(file), bar.query.isEmpty { movedFrom = (focused.file, self.place, row) }
        if isStepping, !list.notes.isEmpty, !list.notes.contains(where: { $0.file == focused.file }) { browse(to: list.notes[min(row ?? 0, list.notes.count - 1)].file) }
        toast.show(done.count > 1 ? "Moved \(done.count) notes to \(place.title)" : "Moved to \(place.title)")
    }

    /// Returns whether the last thing done was a move.
    private func undoMove() -> Bool {
        guard let last = moves.popLast() else { return false }
        finishVersions()
        guard last.notes.allSatisfy({ $0.from != nil }) else {
            let done = refile(last.notes.map(\.file)) { try store.undo($0, keepsDate: true)?.file ?? $0 }
            if last.wasStepping, let file = done.first { browse(to: file) }
            toast.show(done.count > 1 ? "Topics put back" : "Topic put back")
            return true
        }
        let done = put(last.notes.compactMap { note in note.from.map { (note.file, $0) } })
        if last.wasStepping, let file = done.first { browse(to: file) }
        toast.show(Set(last.notes.map(\.from)).count == 1 ? "Moved back to \(last.notes[0].from!.title)" : "Moved back")
        return true
    }

    /// Puts notes in places. Returns the notes' file names.
    private func put(_ notes: [(file: String, place: Place)]) -> [String] {
        let places = Dictionary(notes.map { ($0.file, $0.place) }, uniquingKeysWith: { first, _ in first })
        return refile(notes.map(\.file)) { file in try places[file].map { try store.move(file, to: $0) } ?? file }
    }

    /// Changes the tags that say where notes belong. The carets stay where they are. Returns the notes' file names.
    private func refile(_ files: [String], _ change: (String) throws -> String) -> [String] {
        let carets = strip.panes.map { ($0, $0.text.selectedRange()) }
        let done = files.map { file in
            let new = attempt { try change(file) } ?? file
            if new != file { moved(file, to: new) }
            return new
        }
        syncPanes()
        for (pane, caret) in carets where NSMaxRange(caret) <= (pane.text.string as NSString).length { pane.text.setSelectedRange(caret) }
        _ = attempt { try store.save() }
        refreshList()
        strip.panes.forEach { updateLabels(of: $0) }
        return done
    }

    // MARK: Topics

    private(set) var topicPicker: TopicPicker?

    @objc public func chooseTopic(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        useNotePane()
        let several = list.selectedFiles
        askTopic(of: (several.count > 1 ? several : [focused.file]).map(settled))
    }

    private func askTopic(of files: [String]) {
        let topics = Set(files.map { store.note($0)?.topic })
        ask(.choose(current: topics.count == 1 ? topics.first! : nil, count: files.count), for: files)
    }

    /// Files notes under a topic, or none. In the index, the next note without one is shown after the open note got its topic, so that several can be done in a row.
    private func setTopic(_ name: String?, of files: [String]) {
        finishVersions(returning: versions != nil)
        saveNow() // what was typed is saved first, with its own date
        let files = files.filter { store.note($0).map { $0.topic != name } ?? false }
        guard !files.isEmpty else { return toast.show(name.map { "Already in \($0)" } ?? "No topic") }
        let isOpen = files.contains(focused.file)
        var next: String?
        if isOpen, showsIndex, name != nil, folded?.contains(NoteStore.noTopic) != true, store.note(focused.file)?.topic == nil {
            let unfiled = store.groups(in: place, byTopic: true, order: order).first { $0.title == NoteStore.noTopic }?.notes.map(\.file) ?? []
            if let row = unfiled.firstIndex(of: focused.file) { next = unfiled[row...].first { !files.contains($0) } ?? unfiled[..<row].last { !files.contains($0) } }
        }
        let top = list.top
        let done = refile(files) { try store.setTopic(name, on: $0) }
        moves.append((done.map { ($0, nil) }, next != nil))
        if let next { browse(to: next) } else if !isOpen { list.top = top } // the list stays where it was clicked
        toast.show((done.count > 1 ? "\(done.count) notes: " : "") + (name ?? "no topic"))
    }

    @objc public func renameTopic(_ sender: Any?) {
        guard !store.topics.isEmpty else { return Beep.play() }
        finishVersions()
        useNotePane()
        ask(.pick)
    }

    private func ask(_ task: TopicPicker.Task, for files: [String] = []) {
        hideLinks()
        closeShortcuts(returnsFocus: true)
        topicPicker?.onClose?(nil, true)
        let picker = TopicPicker(task, topics: store.topics), wasSearching = bar.isActive, before = window.firstResponder
        picker.onClose = { [weak self] answer, returnsFocus in
            guard let self else { return }
            self.topicPicker?.onClose = nil
            self.topicPicker?.removeFromSuperview()
            self.topicPicker = nil
            if returnsFocus { if wasSearching { self.bar.activate() } else { self.window.makeFirstResponder(before) } }
            switch answer {
            case .topic(let name)?: self.setTopic(name, of: files)
            case .rename(let old, let name)?: self.renameTopic(old, to: name)
            case nil: break
            }
        }
        topicPicker = picker
        root.addSubview(picker)
        picker.frame = root.bounds
        picker.autoresizingMask = [.width, .height]
        picker.activate()
    }

    /// Changes a note, open or not, without moving the carets.
    private func edit(_ file: String, _ change: (String) throws -> String) {
        strip.panes.forEach(commit)
        let carets = strip.panes.map { ($0, $0.text.selectedRange()) }
        guard let new = attempt({ try change(file) }) else { return }
        changed(file, to: new)
        for (pane, caret) in carets where NSMaxRange(caret) <= (pane.text.string as NSString).length { pane.text.setSelectedRange(caret) }
        refreshList()
    }

    private func renameTopic(_ old: String, to name: String) {
        strip.panes.forEach(commit)
        saveNow() // what was typed is saved first, with its own date
        guard attempt({ try store.renameTopic(old, to: name) }) != nil else { return }
        foldedTopics.subtract(Listing.allCases.map { $0.rawValue + "/" + old })
        syncPanes()
        _ = attempt { try store.save() }
        refreshList()
    }

    // MARK: Shortcuts

    private(set) var shortcuts: ShortcutsPanel?

    @objc public func showShortcuts(_ sender: Any?) {
        if shortcuts != nil { return closeShortcuts(returnsFocus: true) }
        topicPicker?.onClose?(nil, true)
        guard let menu = NSApp.mainMenu else { return }
        finishVersions()
        hideLinks()
        let panel = ShortcutsPanel(menu: menu, workspace: self), wasSearching = bar.isActive, before = window.firstResponder
        panel.onClose = { [weak self] returnsFocus in
            guard let self else { return }
            self.shortcuts?.onClose = nil
            self.shortcuts?.removeFromSuperview()
            self.shortcuts = nil
            guard returnsFocus else { return }
            if wasSearching { self.bar.activate() } else { self.window.makeFirstResponder(before) }
        }
        shortcuts = panel
        root.addSubview(panel)
        panel.frame = root.bounds
        panel.autoresizingMask = [.width, .height]
        panel.activate()
    }

    private(set) var palette: CommandPalette?

    /// Runs any command by its name, on what had the keyboard before.
    @objc public func showCommands(_ sender: Any?) {
        guard palette == nil else { palette?.onClose?(nil, true); return }
        guard let menu = NSApp.mainMenu else { return }
        closeShortcuts(returnsFocus: true)
        topicPicker?.onClose?(nil, true)
        placePicker?.onClose?(nil, true)
        finishVersions(returning: versions != nil)
        hideLinks()
        let box = CommandPalette(menu: menu), wasSearching = bar.isActive, before = window.firstResponder
        box.onClose = { [weak self] item, returnsFocus in
            guard let self else { return }
            self.palette?.onClose = nil
            self.palette?.removeFromSuperview()
            self.palette = nil
            if returnsFocus { if wasSearching { self.bar.activate() } else { self.window.makeFirstResponder(before) } }
            if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        }
        palette = box
        root.addSubview(box)
        box.frame = root.bounds
        box.autoresizingMask = [.width, .height]
        box.activate()
    }

    private func closeShortcuts(returnsFocus: Bool) { shortcuts?.onClose?(returnsFocus) }

    // MARK: The [[ and # lists

    /// What is typed at the caret that a list can finish, a link before a tag.
    private var unfinished: (query: String, range: NSRange, isTag: Bool)? {
        let caret = focused.text.selectedRange().location, text = focused.text.string
        if let link = Links.unfinished(caret: caret, in: text) { return (link.query, link.range, false) }
        return Tag.unfinished(caret: caret, in: text).map { ($0.query, $0.range, true) }
    }

    private func updateLinks(typed: Bool) {
        let view = focused.text
        let caret = view.selectedRange()
        guard caret.length == 0, !view.hasMarkedText(), window.firstResponder === view,
              let link = unfinished else {
            dismissedLink = nil
            return hideLinks()
        }
        guard typed || !linkCard.isHidden, dismissedLink != link.range.location else { return hideLinks() }
        if link.isTag {
            let tags = store.tagSuggestions(for: link.query, excluding: focused.file)
            suggestions = .tags(tags.map(\.tag))
            linkList.show(tags.map { .init(title: $0.tag, detail: $0.detail) })
        } else if let url = WebPage.address(inLink: link.query) {
            suggestions = .page(url)
            let known = store.note(about: url)
            linkList.show([known.map { .init(title: $0.title, detail: "Your note about this page") } ?? .init(title: "Open this page and start a note about it", isNew: true)])
        } else {
            let choices = store.choices(for: link.query, excluding: focused.file)
            suggestions = .notes(choices)
            linkList.show(choices.map {
                switch $0 {
                case .note(_, let title, let preview): .init(title: title, detail: preview)
                case .create(let title): .init(title: "Create “\(title)”", isNew: true)
                }
            })
        }
        guard !linkList.choices.isEmpty else { return hideLinks() }
        let screen = view.firstRect(forCharacterRange: NSRange(location: link.range.location, length: 0), actualRange: nil)
        let line = root.convert(window.convertFromScreen(screen), from: nil)
        let size = NSSize(width: 440, height: linkList.height)
        var origin = NSPoint(x: line.minX - 18, y: line.maxY + 6)
        if origin.y + size.height > root.bounds.height - 12 { origin.y = line.minY - size.height - 6 }
        origin.x = max(12, min(origin.x, root.bounds.width - size.width - 12))
        linkCard.frame = NSRect(origin: NSPoint(x: round(origin.x), y: round(origin.y)), size: size)
        linkList.frame = linkCard.bounds
        linkCard.isHidden = false
    }

    private func hideLinks() { linkCard.isHidden = true }

    private func acceptLink(beside: Bool, opens: Bool = false) {
        let view = focused.text
        hideLinks()
        guard let link = unfinished else { return }
        if case .tags(let tags) = suggestions { return link.isTag && tags.indices.contains(linkList.index) ? accept(tags[linkList.index], for: link.range) : () }
        if case .page(let url) = suggestions {
            let closed = (view.string as NSString).substring(from: NSMaxRange(link.range)).hasPrefix("]]")
            return linkPage(url, replacing: NSRange(location: link.range.location, length: link.range.length + (closed ? 2 : 0)), in: view)
        }
        guard case .notes(let choices) = suggestions, !link.isTag, choices.indices.contains(linkList.index) else { return }
        let choice = choices[linkList.index]
        let note: Note? = switch choice {
        case .note(let file, _, _): store.note(file)
        case .create(let title): attempt { try store.create(title: title) }
        }
        guard let note else { return }
        var range = link.range
        if (view.string as NSString).substring(from: NSMaxRange(range)).hasPrefix("]]") { range.length += 2 }
        view.replace(range, with: store.linkTarget(for: note) + "]]")
        view.setSelectedRange(NSRange(location: range.location + (store.linkTarget(for: note) as NSString).length + 2, length: 0))
        if beside || opens { open(note.file, beside: beside) }
    }

    private func accept(_ tag: String, for range: NSRange) {
        let view = focused.text
        if focused.part == .body, tag.hasPrefix("#topic/"), let done = Topic.completed(String(tag.dropFirst(7)), at: range, in: view.string) {
            edit(focused.file) { try store.update($0, text: done.text) }
            view.setSelectedRange(NSRange(location: done.caret, length: 0))
            return toast.show(String(tag.dropFirst(7)))
        }
        view.replace(range, with: tag)
        view.setSelectedRange(NSRange(location: range.location + (tag as NSString).length, length: 0))
        dismissedLink = range.location
        hideLinks()
    }

    func textView(_ view: NoteTextView, handles command: Selector) -> Bool {
        guard !linkCard.isHidden else {
            if let (pane, passage, _) = writing, pane.text === view {
                if command == #selector(NSResponder.cancelOperation) { endWriting(keeping: isRevising, movesCaret: !isRevising); return true }
                if command == #selector(NSResponder.insertNewline), !isRevising, !(view.string as NSString).substring(with: passage.range).contains(where: \.isNewline) { endWriting(movesCaret: true); return true }
            }
            guard command == #selector(NSResponder.cancelOperation) else { return false }
            if closeQuestion() { return true }
            if drafting != nil { endDrafting(); return true }
            if focused.part == .points { if let host = focused.host { focus(host) }; return true }
            if focused.side != nil { closeSide(of: focused); return true }
            if focused.part == .overflow { toggleOverflow(nil) } else if !bar.query.isEmpty { clearSearch() }
            return true // otherwise Escape opens the Mac's word completion list
        }
        switch command {
        case #selector(NSResponder.moveDown): linkList.move(by: 1)
        case #selector(NSResponder.moveUp): linkList.move(by: -1)
        case #selector(NSResponder.insertNewline), #selector(NSResponder.insertTab): acceptLink(beside: false)
        case #selector(NSResponder.cancelOperation):
            dismissedLink = unfinished?.range.location
            hideLinks()
        default: return false
        }
        return true
    }

    // MARK: Editing and saving

    func textViewDidFocus(_ view: NoteTextView) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        if replacing?.pane === pane { dropPage() } else { putPageBack() }
        if writing?.pane !== pane { finishVersions() }
        let isOther = (focused.host ?? focused) !== (pane.host ?? pane) || newPane?.pane === pane
        if focused !== pane { hideLinks(); saveNow() }
        focused = pane
        if pane.isBrowsing { pane.isBrowsing = false; syncPoints(of: pane) }
        if pane.noteState == .peeking { strip.setNote(.shown, for: pane) }
        settleNewPane(with: pane)
        strip.focus(pane)
        if isOther { searchForPane() }
        list.select(pane.file)
        updateLit(from: pane)
        updateHint()
        remember()
    }

    public func textDidChange(_ notification: Notification) {
        guard !isSyncing, let view = notification.object as? NoteTextView, let pane = strip.panes.first(where: { $0.text === view }) else { return }
        commit(pane)
        tieDrafting(in: pane)
        if pane === focused { updateLinks(typed: true); updateLit(from: pane) }
    }

    /// Hands what was typed in a pane to the store.
    func commit(_ pane: PaneView) {
        guard !pane.text.style.edits.isEmpty else { return }
        let old = pane.file
        let edits = pane.text.style.edits
        pane.text.style.edits = []
        let new = attempt { () -> String in
            var file = old
            // Edits made together are undone together.
            let session = edits.count > 1 || pane.text.isPasting ? { sessionCount += 1; return sessionCount }() : nil
            for edit in edits {
                let passage = writing?.pane === pane ? writing?.passage : nil, old = store.note(file)?.page[pane.part].text ?? ""
                if pane.text.isTyping { words.add(WordLog.added(replacing: edit.range, in: old, with: edit.text)) }
                file = try store.type(file, part: pane.part, replacing: edit.range, with: edit.text, joining: passage?.range, session: session)
                passage?.follow(edit.range, in: old, with: edit.text)
            }
            guard let stored = store.note(file)?.page[pane.part].text, !Content.isSame(stored as NSString, pane.text.string as NSString) else { return file }
            return try store.update(file, part: pane.part, text: pane.text.string) // what is on screen always wins
        }
        changed(old, to: new ?? old)
        if let passage = writing?.passage, passage.writing == nil { endWriting() } else { showWriting() }
    }

    /// After any change to a note: follows a new file name, shows the change in other panes, and saves soon.
    func changed(_ old: String, to new: String) {
        moves = []
        if new != old { moved(old, to: new) } else { syncPanes(showing: new) }
        if focused.file == new { visit(new) }
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.saveNow() }
    }

    /// Carries out a command on the note in a pane. Returns where the passage or text now is.
    @discardableResult
    private func perform(_ command: Command, in pane: PaneView, session: Int? = nil) -> NSRange? {
        commit(pane)
        let old = pane.file
        guard let done = attempt({ try store.perform(command, on: old, by: .me, session: session) }) else { return nil }
        changed(old, to: done.file)
        return done.range
    }

    func textView(_ view: NoteTextView, canUndo isRedo: Bool) -> Bool {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return false }
        return isRedo ? store.canRedo(pane.file) : !moves.isEmpty || store.canUndo(pane.file)
    }

    func textView(_ view: NoteTextView, undo isRedo: Bool) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        hideLinks()
        commit(pane)
        if !isRedo, undoMove() { return }
        let old = pane.file, text = writing.map { content(of: $0.pane).text } ?? ""
        guard let step = attempt({ try isRedo ? store.redo(old) : store.undo(old) }) ?? nil else { return Beep.play() }
        followWriting(from: text)
        changed(old, to: step.file)
        guard step.part == pane.part else { return }
        view.setSelectedRange(NSRange(location: NSMaxRange(step.range), length: 0))
        view.scrollRangeToVisible(step.range)
    }

    func textView(_ view: NoteTextView, paste content: Content) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        commit(pane)
        let old = pane.file
        let range = view.selectedRange()
        guard let new = attempt({ try store.paste(content, into: old, part: pane.part, replacing: range) }) else { return }
        changed(old, to: new)
        view.setSelectedRange(NSRange(location: range.location + content.length, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? NoteTextView, focused != nil, view === focused.text else { return }
        view.matchTypingToLine()
        if !linkCard.isHidden { updateLinks(typed: false) }
        let caret = view.selectedRange().location
        if !isSyncing, writing != nil { finishWritingElsewhere() }
        if !isSyncing, let pane = focused { if drafting != nil { endDraftingElsewhere() }; updateLit(from: pane) }
        guard !isSyncing, versions == nil, writing == nil, view.style.edits.isEmpty, view.style.spans.contains(where: { $0.range.length == 0 && $0.range.location != caret }) else { return }
        let pane: PaneView = focused
        let old = pane.file
        if let new = attempt({ try store.tidy(old, part: pane.part, caret: caret) }) { changed(old, to: new) }
    }

    @objc public func save(_ sender: Any?) { saveNow() }

    public func saveNow() {
        let hadChanges = saveTimer != nil
        saveTimer?.invalidate()
        saveTimer = nil
        for pane in strip.panes {
            if let new = attempt({ try store.settleDraftName(pane.file) }) ?? nil { moved(pane.file, to: new) }
        }
        _ = attempt { try store.save() }
        words.save()
        if hadChanges { strip.panes.forEach { updateLabels(of: $0) } }
        if hadChanges, !bar.isActive { refreshList() }
    }

    func moved(_ old: String, to new: String) {
        if hiddenPoints.remove(old) != nil { hiddenPoints.insert(new) }
        if foldedGroups.remove(old) != nil { foldedGroups.insert(new) }
        if hiddenFaded.remove(old) != nil { hiddenFaded.insert(new) }
        recent = recent.map { $0 == old ? new : $0 }
        for part in [Part.body, .overflow, .points] { places[part.rawValue + "/" + new] = places.removeValue(forKey: part.rawValue + "/" + old) }
        for pane in strip.panes {
            pane.visited = pane.visited.map { $0 == old ? new : $0 }
            if pane.file == old { pane.file = new }
        }
        for index in moves.indices { moves[index].notes = moves[index].notes.map { ($0.file == old ? new : $0.file, $0.from) } }
        if movedFrom?.file == old { movedFrom?.file = new }
        syncPanes()
        // Titles are shown next to links. A new file type does not change them.
        if (old as NSString).deletingPathExtension != (new as NSString).deletingPathExtension {
            for pane in strip.panes { pane.text.restyle(); updateLabels(of: pane) }
        }
        // The search may name the note by its old title.
        if bar.query.hasPrefix("[["), store.linked(bar.query) == nil, focused.file == new, let query = backlinksQuery { bar.query = query }
        refreshList()
        remember()
    }

    /// Shows changes that were made somewhere other than in the pane's own text.
    func syncPanes(showing file: String? = nil) {
        isSyncing = true
        for pane in strip.panes where file == nil || pane.file == file {
            if let note = store.note(pane.file) { pane.text.change(to: note.page[pane.part]) }
            updateUsed(in: pane)
            updateHeader(of: pane)
            updateMarks(of: pane)
            updateThoughts(in: pane)
        }
        isSyncing = false
        refreshSidesSoon()
    }

    func attempt<T>(_ work: () throws -> T) -> T? {
        do { return try work() } catch is Refusal { Beep.play(); return nil } catch {
            if !isShowingError {
                isShowingError = true
                let alert = NSAlert()
                alert.messageText = "Your last change couldn’t be saved"
                alert.informativeText = "Offshoot will keep trying while it’s open.\n\n\(error.localizedDescription)"
                alert.beginSheetModal(for: window) { [weak self] _ in self?.isShowingError = false }
            }
            return nil
        }
    }

    // MARK: Versions

    /// The list of versions while it is open.
    private struct VersionsSession {
        let id: Int
        let pane: PaneView
        /// The caret or selection before the list opened.
        let selection: NSRange
        let passage: PassageVersions
        /// The row selected. The one after the last version starts a new one.
        var selected: Int
        /// The version showing before the rows were stepped through. A new one is copied from it.
        var original: Int
        var isBelow = true
    }

    var versionsAreListed: Bool { versions != nil }

    /// Lists the versions of what is selected, or of the word at the caret. Again, it widens to the sentence and the paragraph.
    @objc public func showVersions(_ sender: Any?) {
        hideLinks()
        if let session = versions { return changeLevel(to: (session.passage.level + 1) % session.passage.levels.count) }
        guard !bar.isActive, window.firstResponder === focused.text else { return Beep.play() }
        let pane: PaneView = focused
        endWriting()
        commit(pane)
        sessionCount += 1
        let id = sessionCount, selection = pane.text.selectedRange()
        let passage = PassageVersions(selection: selection, part: pane.part,
                                      content: { [weak self, weak pane] in if let self, let pane { self.content(of: pane) } else { Content() } },
                                      run: { [weak self, weak pane] command in if let self, let pane { self.perform(command, in: pane, session: id) } else { nil } })
        guard let passage else { return Beep.play() }
        pane.text.scrollRangeToVisible(passage.range)
        versions = VersionsSession(id: id, pane: pane, selection: selection, passage: passage, selected: Self.firstRow(of: passage), original: passage.showing)
        if let place = passageFrame() { versions?.isBelow = root.bounds.height - place.maxY >= 260 || root.bounds.height - place.maxY >= place.minY }
        refreshVersions()
    }

    /// The version showing. Text with no other versions starts on the row for a new one.
    private static func firstRow(of passage: PassageVersions) -> Int { passage.versions.count == 1 ? 1 : passage.showing }

    private func startRows(of passage: PassageVersions) {
        versions?.selected = Self.firstRow(of: passage)
        versions?.original = passage.showing
    }

    private func changeLevel(to level: Int) {
        guard let passage = versions?.passage else { return }
        passage.choose(level: level)
        startRows(of: passage)
        refreshVersions()
    }

    func content(of pane: PaneView) -> Content { store.note(pane.file)?.page[pane.part] ?? Content() }

    private func trimmed(_ range: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        var range = range
        func isSpace(_ index: Int) -> Bool { [9, 10, 13, 32].contains(ns.character(at: index)) }
        while range.length > 0, isSpace(NSMaxRange(range) - 1) { range.length -= 1 }
        while range.length > 0, isSpace(range.location) { range = NSRange(location: range.location + 1, length: range.length - 1) }
        return range.length > 0 ? range : nil
    }

    private func refreshVersions() {
        guard let session = versions else { return }
        session.pane.text.activePassage = session.passage.range
        session.pane.text.setSelectedRange(session.passage.range) // typing replaces it
        versionsCard.isHidden = false
        placeVersions()
        if window.firstResponder !== versionsList { window.makeFirstResponder(versionsList) }
    }

    private func passageFrame() -> NSRect? {
        guard let session = versions else { return nil }
        let text = session.pane.text
        // A passage that was just emptied still has a place in the text.
        let range = session.passage.range
        let frame = range.length > 0 ? text.frame(of: range) : {
            let rect = text.firstRect(forCharacterRange: range, actualRange: nil)
            return text.convert(window.convertFromScreen(rect), from: nil)
        }()
        return frame.map { root.convert($0, from: text) }
    }

    private func placeVersions() {
        guard let session = versions, let place = passageFrame() else { return }
        let text = session.pane.text
        let column = root.convert(NSRect(x: text.textContainerInset.width, y: 0, width: text.textContainer!.size.width, height: 0), from: text)
        let passage = session.passage, levels = passage.levels
        let rows = passage.versions.map { VersionsList.Row(text: $0.content.text, author: $0.author) }
        let isShort = rows.allSatisfy { $0.text.count < 30 && !$0.text.contains(where: \.isNewline) }
        let width = min(isShort ? 340 : column.width + VersionsList.textInset + 18, root.bounds.width - 24)
        let height = versionsList.show(rows, showing: passage.showing, selected: session.selected, levels: levels.map(\.title), level: passage.level, size: textSize, width: width)
        // Close enough to cover the next line whole instead of cutting through it.
        let gap: CGFloat = 3
        let top = Theme.barHeight + 8
        let room = max(140, session.isBelow ? root.bounds.height - place.maxY - gap - 12 : place.minY - gap - top)
        let size = NSSize(width: width, height: min(height, room))
        var origin = NSPoint(x: (isShort ? place.minX : column.minX) - VersionsList.textInset, y: session.isBelow ? place.maxY + gap : place.minY - gap - size.height)
        origin.x = max(12, min(origin.x, root.bounds.width - size.width - 12))
        origin.y = max(top, min(origin.y, root.bounds.height - size.height - 12))
        versionsCard.frame = NSRect(x: round(origin.x), y: round(origin.y), width: round(size.width), height: round(size.height))
        versionsList.frame = versionsCard.bounds
        versionsList.needsLayout = true
        versionsList.layoutSubtreeIfNeeded()
    }

    @objc private func paneScrolled(_ notification: Notification) {
        if let versions, notification.object as? NSView === versions.pane.clip { placeVersions() }
    }

    private func selectVersion(_ row: Int) {
        guard let session = versions, row >= 0, row <= session.passage.versions.count, row != session.selected else { return }
        versions?.selected = row
        session.passage.show(row < session.passage.versions.count ? row : session.original)
        refreshVersions()
    }

    private func removeVersion(_ row: Int) {
        guard let passage = versions?.passage, row < passage.versions.count, passage.versions.count > 1 else { return Beep.play() }
        passage.remove(row)
        startRows(of: passage)
        refreshVersions()
    }

    private func acceptVersion() {
        guard let session = versions else { return }
        guard session.selected == session.passage.versions.count else { return finishVersions(returning: true) }
        // A word, and what was selected, is usually replaced. A longer passage around it is usually changed in part.
        let passage = session.passage
        // Several lines are revised from their old wording, which is copied, so they are not selected.
        let isLong = (session.pane.text.string as NSString).substring(with: passage.range).contains("\n")
        writeVersion(replacing: passage.levels[passage.level].title == "Word" || passage.level == 0 && session.selection.length > 0 && !isLong)
    }

    /// Starts a new version in the note, with the caret at its end or, to replace it, all of it selected.
    @discardableResult
    private func writeVersion(replacing: Bool) -> Bool {
        guard let session = versions else { return false }
        let now = content(of: session.pane), old = session.passage.range
        let isLarge = session.pane.part == .body && (old == now.writingRange || (now.text as NSString).substring(with: old).contains("\n"))
        guard session.passage.write() else { Beep.play(); return false }
        closeVersions()
        writing = (session.pane, session.passage, session.id)
        isRevising = isLarge
        showWriting()
        focus(session.pane)
        let range = session.passage.range
        session.pane.text.setSelectedRange(replacing ? range : NSRange(location: NSMaxRange(range), length: 0))
        session.pane.text.scrollRangeToVisible(range)
        if isLarge { showSide(.wording, of: session.pane) }
        return true
    }

    /// Starts a new wording of all the writing in a note, between its title and its tags. The old wording is kept as its other version.
    func revise(_ pane: PaneView) {
        finishVersions()
        commit(pane)
        guard let body = store.note(pane.file)?.page.body, body.writingRange.length > 0 else { return Beep.play() }
        sessionCount += 1
        let id = sessionCount, caret = pane.text.selectedRange().location
        let passage = PassageVersions(selection: body.writingRange, part: .body,
                                      content: { [weak self, weak pane] in if let self, let pane { self.content(of: pane) } else { Content() } },
                                      run: { [weak self, weak pane] command in if let self, let pane { self.perform(command, in: pane, session: id) } else { nil } })
        guard let passage, passage.write() else { return Beep.play() }
        writing = (pane, passage, id)
        isRevising = true
        showWriting()
        focus(pane)
        pane.text.setSelectedRange(NSRange(location: min(max(caret, passage.range.location), NSMaxRange(passage.range)), length: 0))
        showSide(.wording, of: pane)
    }

    /// Closes the list, and ends the writing of a new version.
    func finishVersions(returning: Bool = false) {
        endWriting()
        guard let session = versions else { return }
        store.end(session.id, on: session.pane.file)
        closeVersions()
        session.pane.text.setSelectedRange(NSRange(location: NSMaxRange(session.passage.range), length: 0))
        if returning { focus(session.pane) }
    }

    private func cancelVersions() {
        guard let session = versions else { return }
        let old = session.pane.file
        let new = attempt { try store.cancel(session.id, on: old) } ?? old
        closeVersions()
        changed(old, to: new)
        session.pane.text.setSelectedRange(session.selection)
        focus(session.pane)
    }

    private func closeVersions() {
        versions?.pane.text.activePassage = nil
        versions = nil
        versionsCard.isHidden = true
    }

    // MARK: Writing a new version

    /// Shows where the new version is, and makes what is typed at its ends part of it.
    private func showWriting() {
        guard let (pane, passage, _) = writing else { return }
        pane.text.activePassage = isRevising ? nil : passage.range // a whole note needs no shade
        pane.text.style.joining = passage.range
    }

    private func endWriting(keeping: Bool = true, movesCaret: Bool = false) {
        guard let (pane, passage, id) = writing else { return }
        commit(pane)
        writing = nil
        isRevising = false
        if keeping { passage.finish() } else { passage.cancel() }
        store.end(id, on: pane.file)
        pane.text.activePassage = nil
        pane.text.style.joining = nil
        if movesCaret { pane.text.setSelectedRange(NSRange(location: min(NSMaxRange(passage.range), (pane.text.string as NSString).length), length: 0)) }
    }

    /// Follows undo or a change from another device, which may have taken the new version away.
    private func followWriting(from old: String) {
        guard let (pane, passage, _) = writing else { return }
        passage.follow(changeFrom: old)
        if passage.writing != nil { return showWriting() }
        writing = nil
        isRevising = false
        pane.text.activePassage = nil
        pane.text.style.joining = nil
    }

    /// Moving the caret away from the new version finishes it. The caret also moves in the middle of an edit, so this looks once that is over.
    private func finishWritingElsewhere() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let (pane, passage, _) = self.writing, !pane.text.hasMarkedText(), pane.text.style.edits.isEmpty else { return }
            let caret = pane.text.selectedRange()
            if caret.location < passage.range.location || NSMaxRange(caret) > NSMaxRange(passage.range) { self.endWriting() }
        }
    }

    /// In text that has versions these switch them. Anywhere else they move between panes.
    @objc public func nextVersion(_ sender: Any?) { if isInWording { stepWording(1, in: focused) } else if isAtVersions { stepVersion(1) } else { move(.down) } }
    @objc public func previousVersion(_ sender: Any?) { if isInWording { stepWording(-1, in: focused) } else if isAtVersions { stepVersion(-1) } else { move(.up) } }

    /// Whether the old wording beside the note has the keyboard.
    private var isInWording: Bool { focused.side?.mode == .wording && focused.side?.hasFocus == true }

    private var isAtVersions: Bool {
        if versions != nil || writing != nil { return true }
        guard window.firstResponder === focused.text else { return false }
        commit(focused)
        return content(of: focused).span(at: focused.text.selectedRange(), where: { $0.variants != nil }) != nil
    }

    /// Shows another version of the passage at the caret.
    private func stepVersion(_ offset: Int) {
        if let session = versions { return selectVersion(session.selected + offset) }
        endWriting(movesCaret: true)
        guard let view = window.firstResponder as? NoteTextView, view === focused.text else { return Beep.play() }
        let pane: PaneView = focused
        commit(pane)
        let content = content(of: pane)
        let caret = view.selectedRange()
        guard let index = content.span(at: caret, where: { $0.variants != nil }), let variants = content.spans[index].variants else { return Beep.play() }
        let start = content.spans[index].range.location
        let next = (variants.showing + offset + variants.count) % variants.count
        guard let range = perform(.showVersion(part: pane.part, passage: index, version: next), in: pane) else { return }
        view.setSelectedRange(NSRange(location: start + min(caret.location - start, range.length), length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }

    @objc public func keepVersion(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        let pane: PaneView = focused
        commit(pane)
        let caret = pane.text.selectedRange()
        guard !bar.isActive, let index = content(of: pane).span(at: caret, where: { $0.variants != nil }) else { return Beep.play() }
        perform(.settle(part: pane.part, passage: index), in: pane)
    }

    // MARK: Fading and overflow

    /// The selection, or the sentence at the caret.
    private func chosenText(in pane: PaneView, or level: Passage = .sentence) -> NSRange? {
        let selection = pane.text.selectedRange()
        return selection.length > 0 ? trimmed(selection, in: pane.text.string) : level.range(around: selection, in: pane.text.string)
    }

    @objc public func fade(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        let pane: PaneView = focused
        guard !bar.isActive else { return Beep.play() }
        commit(pane)
        let caret = pane.text.selectedRange()
        if let index = content(of: pane).span(at: caret, where: \.isGhost) {
            perform(.unghost(part: pane.part, passage: index), in: pane)
        } else if let range = chosenText(in: pane) {
            perform(.ghost(part: pane.part, range: range), in: pane)
            pane.text.setSelectedRange(caret.length > 0 ? NSRange(location: NSMaxRange(range), length: 0) : caret)
        } else { Beep.play() }
    }

    /// Opens the overflow on the right of its note, or closes it.
    @objc public func toggleOverflow(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        hideLinks()
        if bar.isActive { focusEditor() }
        let pane: PaneView = focused.host ?? focused
        if let open = overflow(of: pane) {
            if focused === open { focus(pane) }
            leave(open)
            strip.remove(open)
        } else { focus(addPane(pane.file, at: .overflow(of: pane), beside: pane, part: .overflow)) }
        remember()
    }

    /// Moves the selection or sentence to the overflow, or from the overflow to the caret in the note.
    @objc public func setAside(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        guard !bar.isActive else { return Beep.play() }
        let pane: PaneView = focused
        commit(pane)
        guard pane.part != .points else { return Beep.play() }
        if let host = pane.host {
            guard let range = chosenText(in: pane, or: .paragraph) else { return Beep.play() }
            guard let moved = perform(.bringBack(range: range, to: host.text.selectedRange().location), in: pane) else { return }
            host.text.setSelectedRange(NSRange(location: NSMaxRange(moved), length: 0))
            host.text.scrollRangeToVisible(moved)
        } else {
            guard let range = chosenText(in: pane) else { return Beep.play() }
            guard let moved = perform(.setAside(range: range), in: pane) else { return }
            if let overflow = overflow(of: pane) { overflow.text.scrollRangeToVisible(moved) }
        }
    }

    // MARK: Other commands

    @objc public func renameNote(_ sender: Any?) {
        finishVersions()
        if bar.isActive { focusEditor() }
        useNotePane()
        saveNow()
        focused.beginRename()
    }

    private func rename(_ pane: PaneView, to title: String?) {
        if let title {
            let old = pane.file
            if let new = attempt({ try store.rename(old, to: title) }) ?? nil { moved(old, to: new) }
            _ = attempt { try store.save() }
        }
        if window.firstResponder === window || !(window.firstResponder is NSTextView) || pane === focused { focus(pane) }
    }

    @objc public func trashNote(_ sender: Any?) {
        hideLinks()
        finishVersions()
        useNotePane()
        saveNow()
        trash(focused.file)
    }

    private func trash(_ files: [String]) {
        hideLinks()
        finishVersions()
        useNotePane()
        saveNow()
        let notes = files.compactMap { store.note($0) }
        files.forEach(trash)
        let gone = notes.filter { store.note($0.file) == nil }.map(\.title)
        guard !gone.isEmpty else { return } // the failure is shown already
        toast.show(gone.count == 1 ? "Moved “\(gone[0].count > 40 ? gone[0].prefix(40) + "…" : gone[0])” to the Trash" : "Moved \(gone.count) notes to the Trash")
    }

    private func trash(_ file: String) {
        // A search for the links to this note ends with it, and the next note is the one below it in the whole list.
        if store.linked(bar.query)?.file == file { clearSearch() }
        let row = list.selectedRow ?? 0
        guard attempt({ try store.trash(file) }) != nil else { return }
        places["body/" + file] = nil
        places["overflow/" + file] = nil
        for pane in strip.panes where pane !== focused && pane.file == file {
            guard pane.noteState == .hidden else { strip.remove(pane); continue }
            pane.file = store.createDraft().file // its page stays
            (pane.visited, pane.position) = ([pane.file], 0)
            load(pane)
        }
        guard focused.file == file else { refreshList(); return remember() }
        list.show(results, folded: folded)
        let next = list.notes.indices.contains(row) ? list.notes[row] : list.notes.last ?? store.createDraft()
        focused.visited[focused.position] = next.file
        focused.file = next.file
        load(focused)
        refreshList()
        remember()
    }

    @objc public func copyLink(_ sender: Any?) {
        copyLinks(to: [focused.file])
    }

    private func copyLinks(to files: [String]) { copy(files.compactMap { store.note($0) }.map { "[[\(store.linkTarget(for: $0))]]" }) }

    private func copy(_ lines: [String]) {
        guard !lines.isEmpty else { return Beep.play() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    /// The name a note's file keeps once what was typed is in it: a new note's file is named after its heading.
    private func settled(_ file: String) -> String {
        let pane = strip.panes.first { $0.file == file }
        strip.panes.forEach(commit)
        let file = pane?.file ?? file
        guard let new = attempt({ try store.settleDraftName(file) }) ?? nil else { return file }
        moved(file, to: new)
        return new
    }

    /// What a right-click on a note in the list offers. It acts on that note, or on all the selected ones when it is one of them, and leaves the open note alone.
    private func actions(for files: [String]) -> [NSMenuItem] {
        let files = files.map(settled)
        guard let note = store.note(files[0]) else { return [] }
        let count = files.count > 1 ? " \(files.count) Notes" : ""
        let move = NSMenuItem(title: "Move\(count) to", action: nil, keyEquivalent: "")
        move.submenu = NSMenu()
        for place in Place.allCases {
            let item = ActionItem(place.title) { [weak self] in self?.move(files, to: place) }
            item.state = files.allSatisfy { store.note($0)?.place == place } ? .on : .off
            move.submenu?.addItem(item)
        }
        let copyLinks = ActionItem(files.count > 1 ? "Copy Links to\(count)" : "Copy Link to Note") { [weak self] in self?.copyLinks(to: files) }
        let trash = ActionItem("Move\(count) to Trash") { [weak self] in self?.trash(files) }
        let topic = NSMenuItem(title: files.count > 1 ? "Topic of\(count)" : "Topic", action: nil, keyEquivalent: "")
        topic.submenu = NSMenu()
        for name in Topic.choices(typed: "", current: nil, topics: store.topics).compactMap(\.name) {
            let item = ActionItem(name) { [weak self] in self?.setTopic(name, of: files) }
            item.state = files.allSatisfy { store.note($0)?.topic == name } ? .on : .off
            topic.submenu?.addItem(item)
        }
        topic.submenu?.addItem(.separator())
        topic.submenu?.addItem(ActionItem("New Topic…") { [weak self] in self?.askTopic(of: files) })
        if files.contains(where: { store.note($0)?.topic != nil }) { topic.submenu?.addItem(ActionItem("No Topic") { [weak self] in self?.setTopic(nil, of: files) }) }
        guard files.count == 1 else { return [move, topic, copyLinks, .separator(), trash] }
        let file = note.file
        return [
            ActionItem("Open Beside") { [weak self] in self?.open(file, beside: true) },
            .separator(),
            copyLinks,
            ActionItem("Copy Link for Other Apps") { [weak self] in self?.copy(self?.store.appLink(for: file).map { [$0.absoluteString] } ?? []) },
            .separator(),
            ActionItem("Rename") { [weak self] in self?.open(file, beside: false); self?.renameNote(nil) },
            move,
            topic,
            ActionItem(note.isPinned ? "Unpin" : "Pin to Top") { [weak self] in
                guard let self else { return }
                self.finishVersions(returning: self.versions != nil)
                self.edit(file) { try self.store.toggle(tag: Tag.pinned, on: $0) }
            },
            ActionItem("Show in Finder") { [weak self] in self?.saveNow(); self?.reveal(file) },
            .separator(),
            trash,
        ]
    }

    /// Pinned notes stay at the top of the list, whatever its order.
    @objc public func togglePin(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        edit((focused.host ?? focused).file) { try store.toggle(tag: Tag.pinned, on: $0) }
    }

    /// Formatting applies to the note's own text, not to a row in the list of versions.
    private var editingText: NoteTextView? { versions == nil ? focused.text : nil }

    @objc public func toggleBold(_ sender: Any?) { editingText?.toggle("*", older: "**") }
    @objc public func toggleItalic(_ sender: Any?) { editingText?.toggle("_") }
    @objc public func addLink(_ sender: Any?) { if let editingText { editingText.addLink() } else { Beep.play() } }
    @objc public func toggleStrikethrough(_ sender: Any?) { if versions == nil, focused.part == .points { crossOutPoints() } else { editingText?.toggle("~~") } }

    /// Set by the app. Without it there is nowhere to publish to.
    public var publisher: Publisher? { didSet { refreshList(); strip.panes.forEach { updateLabels(of: $0) } } }

    func prepareToPublish() {
        finishVersions(returning: versions != nil)
        commit(focused)
        saveNow()
    }

    /// Saves what the note says now as ordinary Markdown: the versions showing, without faded text or overflow.
    @objc public func exportMarkdown(_ sender: Any?) {
        finishVersions(returning: versions != nil)
        guard let note = store.note(focused.file), let markdown = store.markdown(note.file) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = note.title + ".md"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.export(markdown, to: url)
        }
    }

    func export(_ markdown: String, to url: URL) {
        do { try Data(markdown.utf8).write(to: url, options: .atomic) } catch { NSAlert(error: error).beginSheetModal(for: window) }
    }

    @objc public func showInFinder(_ sender: Any?) {
        saveNow()
        reveal(focused.file)
    }

    private func reveal(_ file: String) {
        let url = store.url(file)
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: url.path) ? url : store.folder])
    }

    @objc public func toggleList(_ sender: Any?) {
        root.showsList.toggle()
        defaults.set(!root.showsList, forKey: "hidesList")
    }

    @objc public func sortByCreated(_ sender: Any?) { sort(.created) }
    @objc public func sortByModified(_ sender: Any?) { sort(.modified) }

    private func sort(_ order: NoteOrder) {
        self.order = order
        defaults.set(order.rawValue, forKey: "sort")
        refreshList()
    }

    @objc public func biggerText(_ sender: Any?) { setTextSize(textSize + 1) }
    @objc public func smallerText(_ sender: Any?) { setTextSize(textSize - 1) }
    @objc public func defaultText(_ sender: Any?) { setTextSize(Theme.defaultTextSize) }

    private func setTextSize(_ size: CGFloat) {
        finishVersions(returning: versions != nil)
        textSize = min(max(size, Theme.textSizes.lowerBound), Theme.textSizes.upperBound)
        defaults.set(Double(textSize), forKey: "textSize")
        for pane in strip.panes {
            pane.text.style.size = textSize
            pane.text.restyle()
            pane.needsLayout = true
        }
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // A page is open alone, so these would act on a note that is out of sight.
        let needsNote = [#selector(renameNote), #selector(trashNote), #selector(copyLink), #selector(togglePin), #selector(showInFinder), #selector(exportMarkdown),
                         #selector(toggleOverflow), #selector(toggleBacklinks), #selector(chooseTopic), #selector(chooseMove), #selector(askQuestion), #selector(addToChangeLog), #selector(nextLink), #selector(previousLink), #selector(toggleLinked), #selector(tuckQuotes), #selector(toggleGroups), #selector(toggleFaded)]
        if focused.noteState == .hidden, let action = item.action, needsNote.contains(action) { return false }
        switch item.action {
        case #selector(sortByCreated): item.state = order == .created ? .on : .off
        case #selector(sortByModified): item.state = order == .modified ? .on : .off
        case #selector(showPlace): item.state = item.representedObject as? String == place.rawValue ? .on : .off
        case #selector(toggleGrouping): item.state = isGrouped ? .on : .off
        case #selector(toggleList): item.title = root.showsList ? "Hide Note List" : "Show Note List"
        case #selector(toggleLinked): item.title = [nil, .wording].contains((focused.host ?? focused).side?.mode) ? "Show Linked Notes" : "Hide Linked Notes"
        case #selector(toggleGroups): item.state = foldedGroups.contains((focused.host ?? focused).file) ? .on : .off
        case #selector(toggleFaded): item.state = hiddenFaded.contains((focused.host ?? focused).file) ? .on : .off
        case #selector(toggleBacklinks): item.title = showsBacklinks(of: focused) ? "Hide Backlinks" : "Show Backlinks"
        case #selector(togglePin): item.title = store.note(focused.file)?.isPinned == true ? "Unpin" : "Pin to Top"
        case #selector(copyAppLink): return current != nil
        case #selector(publishNote), #selector(unpublishNote): return validatePublishing(item)
        case #selector(quoteFromPage): return focused.web?.hasFocus == true
        // These act on the note's caret, which is out of mind while reading the page.
        case #selector(showVersions), #selector(keepVersion), #selector(fade), #selector(setAside), #selector(toggleBold), #selector(toggleItalic), #selector(toggleStrikethrough), #selector(addLink),
             #selector(openLink), #selector(openHere):
            return focused.web?.hasFocus != true
        case #selector(openBeside):
            item.title = focused.web?.hasFocus == true ? "Write in Note About Page" : focused.part == .points ? "Write from Points" : "Open Beside"
        case #selector(iterate):
            let pane: PaneView = focused.host ?? focused
            item.title = list.selectedFiles.count > 1 ? "Start Essay from Notes" : !store.hasPoints(pane.file) ? "Iterate on Note" : points(of: pane) == nil ? "Show Points" : "Hide Points"
            return pane.noteState != .hidden
        case #selector(toggleWording):
            let pane: PaneView = focused.host ?? focused
            item.title = pane.side?.mode == .wording ? "Hide Old Wording" : "Show Old Wording"
            return pane.side?.mode == .wording || otherWording(of: pane) != nil
        case #selector(startNextDraft): return store.hasPoints(focused.file)
        case #selector(showEarlierDraft), #selector(showLaterDraft):
            guard let page = store.note(focused.file)?.page else { return false }
            return page.rounds.indices.contains(page.showing + (item.action == #selector(showEarlierDraft) ? -1 : 1))
        default: break
        }
        return true
    }

    // MARK: Window

    public func reload() { reload(always: true) }

    private func reload(always: Bool) {
        let text = writing.map { content(of: $0.pane).text } ?? ""
        images.forget()
        store.reload(keeping: Set(strip.panes.map(\.file)))
        guard always || shownChanges != store.otherChanges else { return }
        followWriting(from: text)
        syncPanes()
        strip.panes.forEach { updateLabels(of: $0) }
        guard !bar.isActive else { return }
        refreshList()
        shownChanges = store.otherChanges
    }

    /// Picks up changes that Dropbox or another app makes while this window is in front.
    private func watch() {
        let descriptor = Darwin.open(store.folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        var pending: DispatchWorkItem?
        source.setEventHandler { [weak self] in
            pending?.cancel()
            let work = DispatchWorkItem { self?.reload(always: false) } // the folder also changes when a note is saved here
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
    }

    public func close() {
        finishVersions()
        saveNow()
        watcher?.cancel()
        window.delegate = nil
        window.close()
    }

    public func windowDidResize(_ notification: Notification) { hideLinks(); root.layoutSubtreeIfNeeded(); placeVersions() }
    public func windowWillClose(_ notification: Notification) { finishVersions(); saveNow() }

    func remember() {
        guard focused != nil else { return }
        if !focused.isBrowsing, focused.noteState == .shown { visit(focused.file) }
        let notes = strip.panes.filter { $0.part == .body }
        defaults.set(notes.map(\.file), forKey: "openNotes")
        defaults.set(strip.columns.enumerated().flatMap { index, column in column.map { _ in index } }, forKey: "openColumns")
        // Two numbers for each pane: the pane it goes with, or -1, and its place there.
        defaults.set(notes.map { pane in [pane.lead.flatMap { notes.firstIndex(of: $0) } ?? -1, pane.spot.rawValue] }, forKey: "openUnder")
        defaults.set(strip.shares.map { [Double($0.column), Double($0.row), Double($0.web)] }, forKey: "paneShares")
        defaults.set(notes.indices.filter { overflow(of: notes[$0]) != nil }, forKey: "openOverflows")
        defaults.set(notes.map { $0.web?.url.absoluteString ?? "" }, forKey: "openPages")
        defaults.set(notes.indices.filter { notes[$0].noteState != .shown }, forKey: "pagesAlone")
        defaults.set(notes.firstIndex(of: focused.host ?? focused) ?? 0, forKey: "focusedPane")
    }

    private func restore() {
        let saved = defaults.stringArray(forKey: "openNotes") ?? []
        let index = defaults.integer(forKey: "focusedPane")
        let overflows = defaults.array(forKey: "openOverflows") as? [Int] ?? []
        let pages = (defaults.stringArray(forKey: "openPages") ?? []).map { WebPage.address(in: $0) }
        let alone = defaults.array(forKey: "pagesAlone") as? [Int] ?? []
        let columns = defaults.array(forKey: "openColumns") as? [Int] ?? []
        let shares = (defaults.array(forKey: "paneShares") as? [[Double]] ?? []).compactMap { $0.count == 3 && $0.allSatisfy { $0 > 0 } ? PaneView.Shares(column: $0[0], row: $0[1], web: $0[2]) : nil }
        let under = defaults.array(forKey: "openUnder") as? [[Int]] ?? []
        var last: (pane: PaneView, column: Int)?, opened: [Int: PaneView] = [:]
        for (index, file) in saved.enumerated() {
            let page = pages.indices.contains(index) ? pages[index] : nil
            // A page nothing was written about has no note on disk, so it gets a new one.
            let isAlone = page != nil && alone.contains(index)
            let known = store.note(file) ?? (isAlone ? nil : page.flatMap(store.note(about:)))
            guard let note = known ?? page.map({ isAlone ? store.createDraft() : pageDraft($0) }) else { continue }
            // Panes that were in one column are put above each other again.
            let column = columns.indices.contains(index) ? columns[index] : -1
            let above = column >= 0 && column == last?.column ? last?.pane : nil
            let pane = addPane(note.file, at: above.map { .below($0) } ?? .column(after: nil))
            last = (pane, column)
            opened[index] = pane
            if let page {
                showWeb(page, in: pane)
                if isAlone { strip.setNote(.hidden, for: pane) } else if known == nil { nameNote(in: pane, about: page) }
                updateMarks(of: pane)
            }
            if overflows.contains(index), known != nil { _ = addPane(note.file, at: .overflow(of: pane), beside: pane, part: .overflow) }
        }
        for (index, pane) in opened where under.indices.contains(index) && under[index].count == 2 {
            if let lead = opened[under[index][0]], lead !== pane, let spot = PaneView.Spot(rawValue: under[index][1]) { strip.put(pane, under: (lead, spot)) }
        }
        if strip.panes.isEmpty { _ = addPane((store.find("", order: order).first ?? store.createDraft()).file, at: .first) }
        let notes = strip.panes.filter { $0.part == .body }
        if shares.count == notes.count { strip.shares = shares }
        focused = notes[min(index, notes.count - 1)]
        strip.focus(focused)
        window.initialFirstResponder = focused.noteState == .hidden ? focused.web?.page : focused.text
        refreshList()
    }
}

/// Tells other apps, such as Hookmark, the link of the note in use.
private final class NoteWindow: NSWindow {
    var link: (() -> URL?)?
    /// Takes back a move while the search has the keyboard. The search's own undo knows nothing of it.
    var undoMove: (() -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, event.charactersIgnoringModifiers == "z", undoMove?() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func accessibilityDocument() -> String? { link?()?.absoluteString }

    /// Option shortcuts are taken here too, because a key that the menu does not get would type a special character.
    override func sendEvent(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard event.type == .keyDown, modifiers == .option || modifiers == [.option, .shift], let key = event.charactersIgnoringModifiers?.lowercased(),
              let item = NSApp.mainMenu?.items.lazy.flatMap({ $0.submenu?.items ?? [] }).first(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }),
              let action = item.action else { return super.sendEvent(event) }
        if action != #selector(Workspace.showShortcuts) { contentView?.subviews.lazy.compactMap { $0 as? ShortcutsPanel }.first?.onClose?(true) }
        if (item.target as? NSMenuItemValidation)?.validateMenuItem(item) != false { NSApp.sendAction(action, to: item.target, from: item) }
    }
}

private final class RootView: NSView {
    var bar: NSView!
    var list: NSView!
    var strip: NSView!
    var placeBar: NSView!
    var toast: NSView!
    var questionCard: NSView!
    let line = HairlineView()
    let edge = SideEdge()
    /// The question mark in the corner. It fits in the margin that every note has.
    let help: NSButton = {
        let help = NSButton(title: "", target: nil, action: nil)
        help.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "Keyboard Shortcuts")?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        help.imagePosition = .imageOnly
        help.isBordered = false
        help.contentTintColor = Theme.secondary
        help.toolTip = "Keyboard Shortcuts (⌘/)"
        help.refusesFirstResponder = true
        return help
    }()
    var showsList = true { didSet { needsLayout = true } }
    /// The width chosen for the list. A small window may show less of it.
    var listWidth = Theme.listWidth {
        didSet {
            listWidth = min(max(round(listWidth), Theme.listWidths.lowerBound), Theme.listWidths.upperBound)
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        let top = Theme.barHeight
        let height = bounds.height - top
        let width = max(Theme.listWidths.lowerBound, min(listWidth, bounds.width - Theme.paneMinWidth))
        let left = showsList ? width : 0
        bar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: top)
        list.isHidden = !showsList
        line.isHidden = !showsList
        edge.isHidden = !showsList
        placeBar.isHidden = !showsList
        placeBar.frame = NSRect(x: 0, y: top, width: width, height: PlaceBar.height)
        list.frame = NSRect(x: 0, y: top + PlaceBar.height, width: width, height: height - PlaceBar.height)
        toast.setFrameOrigin(NSPoint(x: round(left + (bounds.width - left - toast.frame.width) / 2), y: bounds.height - toast.frame.height + 12))
        questionCard.setFrameOrigin(NSPoint(x: round(left + (bounds.width - left - questionCard.frame.width) / 2), y: bounds.height - questionCard.frame.height + 12))
        line.frame = NSRect(x: width - 1, y: top, width: 1, height: height)
        edge.frame = NSRect(x: width - 4, y: top, width: 8, height: height)
        strip.frame = NSRect(x: left, y: top, width: bounds.width - left, height: height)
        help.frame = NSRect(x: bounds.width - 30, y: bounds.height - 30, width: 22, height: 22)
    }
}
