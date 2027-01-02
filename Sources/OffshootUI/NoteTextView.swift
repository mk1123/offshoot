import AppKit
import OffshootStyle
import OffshootCore

protocol NoteTextViewOwner: AnyObject {
    func textViewDidFocus(_ view: NoteTextView)
    func textView(_ view: NoteTextView, openLink target: String, beside: Bool)
    func textView(_ view: NoteTextView, openWeb url: URL)
    func textView(_ view: NoteTextView, search tag: String)
    /// Returns true when the link list used the key.
    func textView(_ view: NoteTextView, handles command: Selector) -> Bool
    func textView(_ view: NoteTextView, undo isRedo: Bool)
    func textView(_ view: NoteTextView, canUndo isRedo: Bool) -> Bool
    func textView(_ view: NoteTextView, paste content: Content)
    /// Makes the note linked at the caret the one about this page. False when there is no such link, or its note is about another page.
    func textView(_ view: NoteTextView, putPage url: URL) -> Bool
    func textView(_ view: NoteTextView, add pictures: DroppedPictures)
    /// The lines that go along when the line at a place is dragged.
    func textView(_ view: NoteTextView, linesMovingAt place: Int) -> NSRange?
    func textView(_ view: NoteTextView, moveLinesAt place: Int, near target: Int)
    /// Shows what is behind a thought.
    func textView(_ view: NoteTextView, showBehind id: String)
    /// Goes to a thought drawn under a sentence.
    func textView(_ view: NoteTextView, goTo support: Support)
    /// Whether a click on a line was used for the thoughts chosen: with ⌥ it chooses the line itself.
    func textView(_ view: NoteTextView, usesClickAt place: Int, chooses: Bool) -> Bool
}

final class NoteTextView: NSTextView {
    weak var owner: NoteTextViewOwner?
    let style = MarkdownStyle()
    /// Shown while there is no text.
    var placeholder = ""
    /// The passage whose versions are listed.
    var activePassage: NSRange? { didSet { if activePassage != oldValue { needsDisplay = true } } }

    /// What belongs with the paragraph or point at the caret in the pane beside this one.
    var lit: [NSRange] = [] { didSet { if lit != oldValue { needsDisplay = true } } }
    /// Lines chosen to write a sentence above.
    var chosen: [NSRange] = [] { didSet { if chosen != oldValue { needsDisplay = true } } }
    /// The lines being dragged, and the line they would go above.
    private var dragging: (range: NSRange, target: Int?)? { didSet { needsDisplay = true } }

    func configure(size: CGFloat) {
        style.size = size
        textStorage?.delegate = style
        isRichText = false
        importsGraphics = false
        allowsUndo = false // the note keeps its own history, which covers passages too
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = true
        isAutomaticSpellingCorrectionEnabled = true
        isAutomaticTextReplacementEnabled = true
        drawsBackground = false
        insertionPointColor = Theme.accent
        textContainer?.lineFragmentPadding = 0
        layoutManager?.usesFontLeading = false // else lines with words are higher than empty ones, and typing on an empty line moves the text below
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = .width
        textContainer?.widthTracksTextView = true
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        typingAttributes = style.body
    }

    /// Empty space below the last line, so writing is not stuck at the bottom edge. It belongs to this view, because
    /// clicks in a scroll view's own bottom margin never reach the text, even where text is showing.
    private var roomBelow: CGFloat = 0

    func fit(height: CGFloat) {
        // The scroll view sets `minSize` itself, so that cannot tell whether the height is new.
        let room = round(height * 0.4)
        guard roomBelow != room else { return }
        (roomBelow, minSize.height) = (room, height)
        sizeToFit()
    }

    /// The height always follows from the text, whoever asks for a new size, so the space is never added twice.
    override func setFrameSize(_ size: NSSize) {
        guard roomBelow > 0, let layoutManager, let textContainer else { return super.setFrameSize(size) }
        let text = ceil(layoutManager.usedRect(for: textContainer).height) + 2 * textContainerInset.height + (textStorage.map(style.roomAtEnd) ?? 0)
        super.setFrameSize(NSSize(width: size.width, height: max(minSize.height, text + roomBelow)))
    }

    /// Centres a readable column in the given width.
    func fit(width: CGFloat) {
        let advance = ("m" as NSString).size(withAttributes: [.font: Theme.font(style.size)]).width
        let column = min(width - 2 * Theme.minNoteMargin, ceil(advance * Theme.columns))
        let inset = NSSize(width: floor((width - column) / 2), height: 0)
        if frame.width != width { setFrameSize(NSSize(width: width, height: frame.height)) }
        if textContainerInset != inset { textContainerInset = inset }
        textContainer?.size = NSSize(width: width - 2 * inset.width, height: .greatestFiniteMagnitude)
        let room = column - 18 * advance
        if style.maxTitleWidth != room { style.maxTitleWidth = room; style.columnWidth = column; restyle() }
    }

    /// Shows a different note.
    func show(_ content: Content) {
        activePassage = nil
        style.joining = nil
        style.prompt = nil
        lit = []
        style.setSpans([], in: "")
        string = content.text
        style.setSpans(content.spans, in: content.text)
        style.edits = []
        if let textStorage { style.applyAll(to: textStorage) }
        needsDisplay = true
    }

    func restyle() {
        if let textStorage { style.applyAll(to: textStorage) }
        matchTypingToLine()
        needsDisplay = true
    }

    /// Makes only the edit that turns what is shown into `content`, so the caret stays where it was.
    func change(to content: Content) {
        let old = string as NSString
        if !Content.isSame(old, content.text as NSString) {
            let edit = Content.difference(old, content.text as NSString)
            let caret = selectedRange()
            replace(edit.old, with: (content.text as NSString).substring(with: edit.new))
            let length = (content.text as NSString).length
            let moved = caret.location >= NSMaxRange(edit.old) ? caret.location + length - old.length : min(caret.location, edit.old.location)
            setSelectedRange(NSRange(location: max(0, min(moved, length)), length: 0))
        }
        style.edits = []
        let shown = style.spans
        guard shown != content.spans else { return }
        style.setSpans(content.spans, in: content.text)
        needsDisplay = true
        // Only fading and an AI's text change how letters look.
        let changed = (shown.filter { !content.spans.contains($0) } + content.spans.filter { !shown.contains($0) }).filter { $0.variants == nil }.map(\.range)
        guard let first = changed.first, let textStorage else { return }
        style.apply(to: textStorage, around: NSIntersectionRange(changed.reduce(first, NSUnionRange), NSRange(location: 0, length: textStorage.length)))
        matchTypingToLine()
    }

    /// Lines being taken out by the writer, with the text before that.
    private var deletion: (text: String, range: NSRange, new: String)?
    private var isOwnEdit = false

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        let isAllowed = super.shouldChangeText(inRanges: ranges, replacementStrings: strings)
        deletion = nil
        guard isAllowed, !isOwnEdit, !hasMarkedText(), ranges.count == 1, let range = ranges.first?.rangeValue, range.length > 0, let new = strings?.first,
              (string as NSString).rangeOfCharacter(from: .newlines, range: range).location != NSNotFound else { return isAllowed }
        deletion = (NSString(string: string).copy() as! String, range, new)
        return true
    }

    /// Numbers after deleted lines follow on. This is part of the deletion, so undo takes back both.
    private func renumberAfterDeletion() {
        guard let done = deletion else { return }
        deletion = nil
        guard let textStorage, textStorage.length == (done.text as NSString).length - done.range.length + (done.new as NSString).length,
              let change = Lists.deletion(in: done.text, of: done.range, with: done.new) else { return }
        for edit in change.edits.dropFirst() { textStorage.replaceCharacters(in: edit.range, with: edit.text) }
        setSelectedRange(change.selection)
    }

    func replace(_ range: NSRange, with text: String) {
        isOwnEdit = true
        defer { isOwnEdit = false }
        guard shouldChangeText(in: range, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
    }

    /// How far down the text went when it was last looked at.
    private var textBottom: CGFloat = 0

    /// Redraws the lines below an edit when they moved. The text system marks them only once it gets to laying them out, which can be
    /// while the view is drawing; they then stay on screen where they were, and a line shows twice.
    private func redrawMoved(by edits: [(range: NSRange, text: String)]) {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        let bottom = layoutManager.usedRect(for: textContainer).maxY
        defer { textBottom = bottom }
        guard bottom != textBottom || edits.contains(where: { $0.range.length > 1 || $0.text.contains(where: \.isNewline) }) else { return }
        let length = (string as NSString).length, seen = visibleRect
        let first = min(edits.map(\.range.location).min() ?? 0, length)
        let start = (string as NSString).lineRange(for: NSRange(location: first, length: 0)).location
        let top = start < length ? layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: start), effectiveRange: nil).minY + textContainerOrigin.y : 0
        let y = max(seen.minY, top)
        if y < seen.maxY { setNeedsDisplay(NSRect(x: seen.minX, y: y, width: seen.width, height: seen.maxY - y)) }
    }

    /// The caret takes its height from the typing attributes, so they must match the text before it.
    func matchTypingToLine() {
        let caret = selectedRange().location
        var attributes = style.body
        if caret > 0, let textStorage, caret <= textStorage.length, (string as NSString).character(at: caret - 1) != 10 {
            for key in [NSAttributedString.Key.font, .paragraphStyle, .baselineOffset] { attributes[key] = textStorage.attribute(key, at: caret - 1, effectiveRange: nil) }
        }
        typingAttributes = attributes
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { owner?.textViewDidFocus(self) }
        return became
    }

    override func didChangeText() {
        renumberAfterDeletion()
        let edits = style.edits
        if let textStorage { style.styleEdits(in: textStorage) }
        super.didChangeText()
        matchTypingToLine()
        redrawMoved(by: edits)
        if !style.spans.isEmpty || (string as NSString).length < 200 { needsDisplay = true } // marks on passages, and placeholders
    }

    // MARK: Undo, copy and paste

    @objc func undo(_ sender: Any?) {
        owner?.textView(self, undo: false)
        // A word that was put back is meant.
        guard let fixed = lastFix else { return }
        lastFix = nil
        let ns = string as NSString
        if fixed.place + (fixed.typed as NSString).length <= ns.length, ns.substring(with: NSRange(location: fixed.place, length: (fixed.typed as NSString).length)) == fixed.typed { Self.kept.insert(fixed.typed) }
    }

    // MARK: Autocorrect

    private var lastFix: (typed: String, place: Int)?
    /// Words he put back after they were corrected.
    private static var kept: Set<String> = []
    /// What the spelling checker said, since asking about a word it does not know takes several milliseconds.
    private static var fixes: [String: String?] = [:]

    /// Set while text comes from the keyboard or dictation, and not from a command.
    private(set) var isTyping = false

    override func insertText(_ text: Any, replacementRange: NSRange) {
        isTyping = !isPasting
        super.insertText(text, replacementRange: replacementRange)
        isTyping = false
        if let typed = text as? String, [" ", ".", ",", "!", "?", ";", ":", ")"].contains(typed) { correctWord(before: 1) }
    }

    /// Corrects a clear typo once its word is finished. While text is typed, the Mac itself corrects few of them and only underlines the others.
    private func correctWord(before typed: Int) {
        let caret = selectedRange()
        guard isAutomaticSpellingCorrectionEnabled, caret.length == 0, !hasMarkedText(), caret.location >= typed,
              let range = Typo.word(endingAt: caret.location - typed, in: string) else { return }
        let word = (string as NSString).substring(with: range)
        guard !Self.kept.contains(word), let fix = Self.fix(word) else { return }
        replace(range, with: fix)
        setSelectedRange(NSRange(location: caret.location + (fix as NSString).length - range.length, length: 0))
        lastFix = (word, range.location)
    }

    private static func fix(_ word: String) -> String? {
        if let known = fixes[word] { return known }
        let found = NSSpellChecker.shared.correction(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: "en", inSpellDocumentWithTag: 0)
        let fix = found.flatMap { Typo.isClear(word, for: $0) ? $0 : nil }
        fixes[word] = .some(fix)
        return fix
    }
    @objc func redo(_ sender: Any?) { owner?.textView(self, undo: true) }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo): owner?.textView(self, canUndo: false) ?? false
        case #selector(redo): owner?.textView(self, canUndo: true) ?? false
        default: super.validateMenuItem(item)
        }
    }

    /// Text with its versions, next to the plain text that other apps read.
    private static let passages = NSPasteboard.PasteboardType("com.mkhattar.offshoot.passages")

    override func copy(_ sender: Any?) {
        let content = Content(string, spans: style.spans).part(selectedRange())
        super.copy(sender)
        guard !content.spans.isEmpty else { return }
        NSPasteboard.general.addTypes([Self.passages], owner: nil)
        NSPasteboard.general.setString(PageFile.write(Page(body: content)), forType: Self.passages)
    }

    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        insertText("", replacementRange: selectedRange())
    }

    /// Set during a paste, which undo takes back on its own.
    private(set) var isPasting = false

    override func paste(_ sender: Any?) {
        isPasting = true
        defer { isPasting = false }
        if let file = NSPasteboard.general.string(forType: Self.passages) { owner?.textView(self, paste: PageFile.read(file).body) }
        else if let pictures = DroppedPictures(.general) { owner?.textView(self, add: pictures) }
        else if let url = WebPage.address(inLink: NSPasteboard.general.string(forType: .string) ?? ""), owner?.textView(self, putPage: url) == true {}
        else { super.paste(sender) }
    }

    // Without these, Paste is greyed out and drags are refused when there is only a picture.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { super.readablePasteboardTypes + DroppedPictures.types }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + DroppedPictures.types }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        return DroppedPictures(sender.draggingPasteboard) == nil ? operation : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingUpdated(sender)
        return DroppedPictures(sender.draggingPasteboard) == nil ? operation : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let pictures = DroppedPictures(sender.draggingPasteboard) else { return super.performDragOperation(sender) }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)), length: 0))
        owner?.textView(self, add: pictures)
        return true
    }

    // MARK: Keys

    override func doCommand(by selector: Selector) {
        if owner?.textView(self, handles: selector) == true { return }
        super.doCommand(by: selector)
    }

    override func insertNewline(_ sender: Any?) {
        correctWord(before: 0)
        guard let change = Lists.newline(in: string, selection: selectedRange()) else { return super.insertNewline(sender) }
        make(change)
    }

    override func insertTab(_ sender: Any?) {
        guard let change = Lists.shift(in: string, selection: selectedRange(), inward: true) else { return super.insertTab(sender) }
        make(change)
    }

    override func insertBacktab(_ sender: Any?) {
        if let change = Lists.shift(in: string, selection: selectedRange(), inward: false) { make(change) }
    }

    /// Makes several edits as one change.
    private func make(_ change: Lists.Change) {
        guard !change.edits.isEmpty else { return }
        isOwnEdit = true
        defer { isOwnEdit = false }
        for edit in change.edits {
            guard shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
            textStorage?.replaceCharacters(in: edit.range, with: edit.text)
        }
        setSelectedRange(change.selection)
        didChangeText()
        scrollRangeToVisible(change.selection)
    }

    /// Puts marks around the selection or the word at the caret, or takes them away. `older` is another way to write the same.
    func toggle(_ mark: String, older: String? = nil) {
        let selection = selectedRange()
        let words = selection.length > 0 ? selection : selectionRange(forProposedRange: selection, granularity: .selectByWord)
        make(Emphasis.toggled(mark, older: older, in: string, at: words, caret: selection.location))
    }

    /// Links the selection, or the word at the caret, to the address on the clipboard. Without one the caret waits where the address goes.
    func addLink() {
        let selection = selectedRange(), address = WebPage.address(inLink: NSPasteboard.general.string(forType: .string) ?? "")
        let word = selection.length > 0 ? selection : selectionRange(forProposedRange: selection, granularity: .selectByWord)
        let words = selection.length == 0 && (string as NSString).substring(with: word).allSatisfy(\.isWhitespace) ? selection : word
        guard let change = WebLink.adding(address, to: words, in: string) else { return Beep.play() }
        if change.edits.isEmpty { setSelectedRange(change.selection) } else { make(change) }
    }

    func selectLink(forward: Bool) {
        let links = linkRanges, caret = selectedRange()
        guard let link = forward ? links.first(where: { $0.location >= NSMaxRange(caret) }) ?? links.first
            : links.last(where: { NSMaxRange($0) <= caret.location }) ?? links.last else { return Beep.play() }
        setSelectedRange(link)
        scrollRangeToVisible(link)
    }

    /// Links to notes and websites, in order. The line with the note's own ID is not one to go to.
    private var linkRanges: [NSRange] {
        let ns = string as NSString
        let notes = Links.all(in: string).map(\.range).filter { ns.substring(with: ns.lineRange(for: $0)).range(of: #"^uu?id:"#, options: .regularExpression) == nil }
        let named = MarkdownStyle.namedLinks(in: string)
        let bare = Self.addresses?.matches(in: string, range: NSRange(location: 0, length: ns.length)).filter(Self.isWeb).map(\.range) ?? []
        return (notes + named + bare.filter { address in !named.contains { NSIntersectionRange($0, address).length > 0 } }).sorted { $0.location < $1.location }
    }

    private static let addresses = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static func isWeb(_ match: NSTextCheckingResult) -> Bool { ["http", "https"].contains(match.url?.scheme) }

    // MARK: Links

    /// The number at a place in the view, with a little room around it.
    private func badge(at point: NSPoint) -> String? { badges().first { $0.frame.insetBy(dx: -5, dy: -4).contains(point) }?.id }

    /// A text view takes no clicks to the right of its text, where the numbers are.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) ?? (!isHidden && badge(at: convert(point, from: superview)) != nil ? self : nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let id = badge(at: point) { owner?.textView(self, showBehind: id); return }
        if let item = groupItems().first(where: { $0.frame.contains(point) }) { owner?.textView(self, goTo: item.support); return }
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .command, .control]).isEmpty, let index = character(at: event),
           owner?.textView(self, usesClickAt: index, chooses: event.modifierFlags.contains(.option)) == true { return }
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .option]).isEmpty, let index = character(at: event) {
            if let link = Links.all(in: string).first(where: { NSLocationInRange(index, $0.range) }) {
                owner?.textView(self, openLink: link.target, beside: event.modifierFlags.contains(.command))
                return
            }
            if let tag = MarkdownStyle.tag(at: index, in: string) { owner?.textView(self, search: tag); return }
            if let url = webLink(at: index) { owner?.textView(self, openWeb: url); return }
        }
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .option, .command]).isEmpty, let place = grip(at: event), let range = owner?.textView(self, linesMovingAt: place) {
            window?.makeFirstResponder(self)
            dragging = (range, nil)
            NSCursor.closedHand.set()
            return
        }
        super.mouseDown(with: event)
        // A click below the text goes on with the writing, above the tag that says where the note is.
        if event.clickCount == 1, selectedRange() == NSRange(location: (string as NSString).length, length: 0), let layoutManager, let textContainer,
           convert(event.locationInWindow, from: nil).y - textContainerOrigin.y > layoutManager.usedRect(for: textContainer).maxY {
            setSelectedRange(NSRange(location: Place.writingEnd(of: string), length: 0))
        }
    }

    /// The line whose list marker is under the mouse. A drag from anywhere else selects text.
    private func grip(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, !string.isEmpty else { return nil }
        let mouse = convert(event.locationInWindow, from: nil), y = mouse.y - textContainerOrigin.y, x = mouse.x - textContainerOrigin.x
        guard x >= 0, y >= 0, y <= layoutManager.usedRect(for: textContainer).maxY else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: NSPoint(x: x, y: y), in: textContainer))
        let line = (string as NSString).lineRange(for: NSRange(location: index, length: 0))
        guard let marker = Self.marker.firstMatch(in: string, range: line)?.range(at: 1), NSLocationInRange(index, marker) else { return nil }
        return line.location
    }
    private static let marker = try! NSRegularExpression(pattern: #"^[ \t]*([-*+]|\d{1,9}[.)]) "#, options: .anchorsMatchLines)

    override func mouseDragged(with event: NSEvent) {
        guard dragging != nil, let layoutManager, let textContainer else { return super.mouseDragged(with: event) }
        autoscroll(with: event)
        let y = convert(event.locationInWindow, from: nil).y - textContainerOrigin.y
        guard y < layoutManager.usedRect(for: textContainer).maxY else { dragging?.target = (string as NSString).length; return }
        let index = layoutManager.characterIndexForGlyph(at: layoutManager.glyphIndex(for: NSPoint(x: 0, y: max(0, y)), in: textContainer))
        let line = (string as NSString).lineRange(for: NSRange(location: index, length: 0))
        let box = layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: line, actualCharacterRange: nil), in: textContainer)
        dragging?.target = y > box.midY ? NSMaxRange(line) : line.location
    }

    override func mouseUp(with event: NSEvent) {
        guard let done = dragging else { return super.mouseUp(with: event) }
        dragging = nil
        NSCursor.iBeam.set()
        if let target = done.target, target < done.range.location || target > NSMaxRange(done.range) + 1 { owner?.textView(self, moveLinesAt: done.range.location, near: target) }
        else { setSelectedRange(NSRange(location: done.range.location, length: 0)) }
    }

    /// The first press stops at the end of the writing, and the next goes past the note's place.
    override func moveToEndOfDocument(_ sender: Any?) {
        let end = Place.writingEnd(of: string), caret = selectedRange()
        guard end < (string as NSString).length, NSMaxRange(caret) < end else { return super.moveToEndOfDocument(sender) }
        setSelectedRange(NSRange(location: end, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    private func character(at event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, !string.isEmpty else { return nil }
        let mouse = convert(event.locationInWindow, from: nil)
        let point = NSPoint(x: mouse.x - textContainerOrigin.x, y: mouse.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    func webLink(at index: Int) -> URL? {
        if let url = MarkdownStyle.namedLink(at: index, in: string) { return url }
        let line = (string as NSString).lineRange(for: NSRange(location: index, length: 0))
        return Self.addresses?.matches(in: string, range: line).first { NSLocationInRange(index, $0.range) && Self.isWeb($0) }?.url
    }

    // MARK: Thoughts

    /// The number beside each thought that has something behind it.
    func badges() -> [(id: String, count: Int, frame: NSRect)] {
        guard let layoutManager, let textContainer else { return [] }
        let length = (string as NSString).length, end = textContainerOrigin.x + textContainer.size.width
        return style.spans.compactMap { span in
            guard let thought = span.thought, !thought.behind.isEmpty, span.range.length > 0, NSMaxRange(span.range) <= length,
                  !(style.hidesGhosts && style.spans.contains { $0.isGhost && NSIntersectionRange($0.range, span.range) == span.range }) else { return nil }
            let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: span.range.location), effectiveRange: nil), size = Badge.size(thought.behind.count)
            return (thought.id, thought.behind.count, NSRect(x: end + min(Theme.numberGap, floor((bounds.width - end - size.width) / 2)), y: round(textContainerOrigin.y + line.minY + (round(style.size * Theme.lineHeight) - size.height) / 2), width: size.width, height: size.height))
        }
    }

    /// Each thought drawn under a sentence.
    func groupItems() -> [(text: NSAttributedString, support: Support, frame: NSRect)] {
        guard !style.groups.isEmpty, let layoutManager, let textContainer, let textStorage else { return [] }
        var found: [(NSAttributedString, Support, NSRect)] = []
        textStorage.enumerateAttribute(.group, in: NSRange(location: 0, length: textStorage.length)) { group, range, _ in
            guard let group = group as? ThoughtGroup, let line = textStorage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle else { return }
            let last = NSMaxRange(range) - (NSMaxRange(range) > range.location + 1 && (string as NSString).character(at: NSMaxRange(range) - 1) == 10 ? 2 : 1)
            let used = layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: last), effectiveRange: nil)
            let inset = line.firstLineHeadIndent, width = textContainer.size.width - inset
            var y = textContainerOrigin.y + used.minY + round(style.size * Theme.lineHeight) + MarkdownStyle.groupGap
            for (item, height) in zip(group.items, group.heights(width)) {
                found.append((item.text, item.support, NSRect(x: textContainerOrigin.x + inset, y: y, width: width, height: height)))
                y += height
            }
        }
        return found
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager, let textContainer, let textStorage else { return }
        let area = dirtyRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: area, in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        /// Draws text starting where the character at `index` ends, on the same baseline.
        func draw(_ label: NSAttributedString, after index: Int, gap: CGFloat) {
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let spot = layoutManager.location(forGlyphAt: glyph)
            let own = textStorage.attributedSubstring(from: NSRange(location: index, length: 1)).mutableCopy() as! NSMutableAttributedString
            own.removeAttribute(.kern, range: NSRange(location: 0, length: 1))
            guard let font = label.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return }
            label.draw(at: NSPoint(x: textContainerOrigin.x + line.minX + spot.x + own.size().width + gap,
                                   y: textContainerOrigin.y + line.minY + spot.y - font.ascender))
        }
        textStorage.enumerateAttribute(.linkTitle, in: visible) { title, range, _ in
            if let title = title as? String { draw(style.label(title), after: NSMaxRange(range) - 1, gap: round(style.size * 0.4)) }
        }
        drawVersionMarks(in: visible)
        for item in groupItems() where item.frame.intersects(dirtyRect) { item.text.draw(with: item.frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
        PassageMarks(layout: layoutManager, container: textContainer, origin: textContainerOrigin, style: style, storage: textStorage).drawPictures(in: dirtyRect)
        if let prompt = style.prompt, prompt.place > 0, prompt.place <= textStorage.length {
            let used = layoutManager.lineFragmentUsedRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: prompt.place - 1), effectiveRange: nil)
            let width = textContainer.size.width, height = prompt.height(width)
            let top = textContainerOrigin.y + used.minY + round(style.size * Theme.lineHeight) + MarkdownStyle.promptGap
            prompt.text.draw(with: NSRect(x: textContainerOrigin.x, y: top, width: width, height: height), options: .usesLineFragmentOrigin)
        }
        if let target = dragging?.target {
            let place = min(target, textStorage.length)
            let y = place == textStorage.length ? layoutManager.usedRect(for: textContainer).maxY : layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: place), effectiveRange: nil).minY
            Theme.accent.setFill()
            NSRect(x: textContainerOrigin.x - 4, y: textContainerOrigin.y + y - 1, width: textContainer.size.width + 8, height: 2).fill()
        }
        if string.isEmpty, !placeholder.isEmpty {
            NSAttributedString(string: placeholder, attributes: [.font: Theme.font(style.size), .foregroundColor: Theme.faint]).draw(at: textContainerOrigin)
        }
        if string == "# " {
            draw(NSAttributedString(string: "Title", attributes: [.font: Theme.font(style.size, .semibold), .foregroundColor: Theme.faint]),
                 after: textStorage.length - 1, gap: 0)
        }
    }

    /// The first and the last line of a passage with words on them, without measuring those between: a passage can be all of a long note.
    private func ends(of range: NSRange) -> (first: (rect: NSRect, baseline: CGFloat), last: (rect: NSRect, baseline: CGFloat))? {
        let ns = string as NSString, blank: Set<unichar> = [10, 13, 32]
        var from = range.location, to = NSMaxRange(range)
        while from < to, blank.contains(ns.character(at: from)) { from += 1 }
        while to > from, blank.contains(ns.character(at: to - 1)) { to -= 1 }
        guard from < to, let first = lines(of: range, in: NSRange(location: from, length: 1)).first,
              let last = lines(of: range, in: NSRange(location: to - 1, length: 1)).last else { return nil }
        return (first, last)
    }

    /// The part of a passage on each of its lines, and that line's baseline. With `limit`, only the lines that part of the text is on.
    private func lines(of range: NSRange, in limit: NSRange? = nil) -> [(rect: NSRect, baseline: CGFloat)] {
        guard let layoutManager, let textContainer else { return [] }
        let ns = string as NSString
        var found: [(NSRect, CGFloat)] = []
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let wanted = limit.map { NSIntersectionRange(range, $0) } ?? range
        guard wanted.length > 0 else { return [] }
        layoutManager.enumerateLineFragments(forGlyphRange: limit == nil ? glyphs : layoutManager.glyphRange(forCharacterRange: wanted, actualCharacterRange: nil)) { fragment, _, _, line, _ in
            var part = layoutManager.characterRange(forGlyphRange: NSIntersectionRange(line, glyphs), actualGlyphRange: nil)
            while part.length > 0, [10, 13, 32].contains(ns.character(at: NSMaxRange(part) - 1)) { part.length -= 1 }
            guard part.length > 0 else { return }
            let own = layoutManager.glyphRange(forCharacterRange: part, actualCharacterRange: nil)
            let box = layoutManager.boundingRect(forGlyphRange: own, in: textContainer)
            let rect = NSRect(x: box.minX, y: fragment.minY, width: box.width, height: fragment.height)
            found.append((rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y),
                          self.textContainerOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: own.location).y))
        }
        return found
    }

    /// Where a passage is, in this view.
    func frame(of range: NSRange) -> NSRect? {
        let lines = lines(of: range)
        return lines.dropFirst().reduce(lines.first?.rect) { $0?.union($1.rect) }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        // The margin is outside the text, where only the background may draw.
        for badge in badges() where badge.frame.intersects(rect) { Badge.draw(badge.count, in: badge.frame) }
        Theme.underline.setFill()
        for span in style.spans where span.variants != nil && span.range.length > 0 && isWholeParagraph(span.range) {
            guard let (first, last) = ends(of: span.range) else { continue }
            NSRect(x: textContainerOrigin.x - 14, y: round(first.baseline - style.size * 0.8), width: 1, height: round(last.baseline - first.baseline + style.size)).fill()
        }
        let length = (string as NSString).length
        let shaded = ([activePassage, dragging?.range].compactMap { $0 } + lit + chosen).filter { NSMaxRange($0) <= length && $0.length > 0 }
        Theme.passage.setFill()
        guard !shaded.isEmpty, let layoutManager, let textContainer else { return }
        let area = rect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let visible = layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(forBoundingRect: area, in: textContainer), actualGlyphRange: nil)
        for line in shaded.flatMap({ lines(of: $0, in: visible) }) {
            let height = round(style.size * Theme.lineHeight)
            let box = NSRect(x: line.rect.minX - 3, y: round(line.baseline - style.size * 0.275 - height / 2), width: line.rect.width + 6, height: height)
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        }
    }

    /// An underline below each passage that has versions, with a dot for each one. A whole paragraph gets a line in the margin instead.
    private func drawVersionMarks(in visible: NSRange) {
        let gap: CGFloat = 6
        for span in style.spans {
            guard let variants = span.variants, span.range.length > 0, NSIntersectionRange(span.range, visible).length > 0 else { continue }
            guard let last = ends(of: span.range)?.last else { continue }
            let holdsOthers = style.spans.contains { $0.variants != nil && $0.range != span.range && NSIntersectionRange($0.range, span.range) == $0.range && $0.range.length > 0 }
            let drop = round(style.size * 0.38) + (holdsOthers ? 2 : 0)
            let dots = CGFloat(variants.count) * gap
            let y = last.baseline + drop
            Theme.underline.setFill()
            let hasRoom = last.rect.width >= dots + 24
            if !isWholeParagraph(span.range) {
                for line in lines(of: span.range, in: visible) {
                    let isLast = line.baseline == last.baseline
                    NSRect(x: line.rect.minX, y: line.baseline + drop, width: line.rect.width - (isLast && hasRoom ? dots + 3 : 0), height: 1).fill()
                }
            }
            let start = hasRoom ? last.rect.maxX - dots + gap / 2 : last.rect.midX - dots / 2 + gap / 2
            for index in 0..<variants.count {
                let author = index < variants.showing ? variants.before[index].author : index == variants.showing ? variants.author : variants.after[index - variants.showing - 1].author
                VersionDot.draw(at: NSPoint(x: start + CGFloat(index) * gap, y: y + (hasRoom ? 0.5 : 4.5)), radius: index == variants.showing ? 2 : 1.5,
                                isShowing: index == variants.showing, isAI: author == .ai)
            }
        }
    }

    private func isWholeParagraph(_ range: NSRange) -> Bool {
        if (string as NSString).rangeOfCharacter(from: .newlines, range: range).location != NSNotFound { return true }
        let start = NSRange(location: range.location, length: 0)
        guard Passage.paragraph.range(around: start, in: string) == range else { return false }
        return Passage.sentence.range(around: start, in: string) != range
    }

    /// Metadata, links and code are not prose, so they get no spelling marks.
    private static let checkSelector = NSSelectorFromString("annotatedSubstringForProposedRange:actualRange:")

    /// What the spelling check reads. It asks several times at each key and gets whole paragraphs from the Mac's text view, so typing would slow down
    /// as a paragraph grows. `NSTextCheckingClient` allows less for long ones: here it gets the sentences around what it asked for.
    @objc(annotatedSubstringForProposedRange:actualRange:)
    func checkedText(for range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        if let part = checkedPart(for: range), let layoutManager {
            let found = NSMutableAttributedString(string: (string as NSString).substring(with: part))
            var index = part.location
            while index < NSMaxRange(part) {
                var run = NSRange()
                let marks = layoutManager.temporaryAttributes(atCharacterIndex: index, longestEffectiveRange: &run, in: part)
                if !marks.isEmpty { found.setAttributes(marks, range: NSRange(location: run.location - part.location, length: run.length)) }
                index = max(index + 1, NSMaxRange(run))
            }
            actualRange?.pointee = part
            return found
        }
        typealias Check = @convention(c) (NSTextView, Selector, NSRange, NSRangePointer?) -> Unmanaged<NSAttributedString>?
        guard let system = class_getMethodImplementation(NSTextView.self, Self.checkSelector) else { return nil }
        return unsafeBitCast(system, to: Check.self)(self, Self.checkSelector, range, actualRange)?.takeUnretainedValue()
    }

    /// The sentences around a range whose paragraph goes on for long before or after it. Nil when it does not, so that the Mac's own answer is used.
    func checkedPart(for range: NSRange) -> NSRange? {
        let ns = string as NSString, near = 300
        guard range.location != NSNotFound, NSMaxRange(range) <= ns.length else { return nil }
        let paragraphs = ns.paragraphRange(for: range), first = paragraphs.location, last = NSMaxRange(paragraphs)
        /// The nearest start of a sentence, or of a word when there is none near.
        func edge(from place: Int, by step: Int) -> Int {
            for isSentence in [true, false] {
                for offset in 0..<near {
                    let index = place + offset * step
                    guard index > first + 1, index < last else { break }
                    if ns.character(at: index - 1) == 32, !isSentence || [33, 46, 63].contains(ns.character(at: index - 2)) { return index } // ! . ?
                }
            }
            return step < 0 ? first : last
        }
        let start = range.location - first > 2 * near ? edge(from: range.location - near, by: -1) : first
        let end = last - NSMaxRange(range) > 2 * near ? edge(from: NSMaxRange(range) + near, by: 1) : last
        return start == first && end == last ? nil : NSRange(location: start, length: end - start)
    }

    override func setSpellingState(_ value: Int, range: NSRange) {
        let ns = string as NSString
        guard value != 0, NSMaxRange(range) <= ns.length else { return super.setSpellingState(value, range: range) }
        let line = ns.lineRange(for: range)
        let isInFront = Markdown.frontMatter(of: string).map { range.location < NSMaxRange($0) } ?? false
        let isInLink = Links.all(in: string, range: line).contains { NSIntersectionRange($0.range, range).length > 0 }
        let isPicture = textStorage?.attribute(.picture, at: range.location, effectiveRange: nil) != nil
        let ticks = ns.substring(with: NSRange(location: line.location, length: range.location - line.location)).filter { $0 == "`" }.count
        super.setSpellingState(isInFront || isInLink || isPicture || ticks % 2 == 1 ? 0 : value, range: range)
    }

    /// The text reaches below the edges between panes, and would show its own pointer there.
    override func mouseMoved(with event: NSEvent) {
        if let edge = edge(at: event) { edge.cursor.set() } else if badge(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if let edge = edge(at: event) { edge.cursor.set() } else { super.cursorUpdate(with: event) }
    }

    private func edge(at event: NSEvent) -> SideEdge? { window?.contentView?.hitTest(event.locationInWindow) as? SideEdge }

    func highlight(_ words: [String], and links: [NSRange] = []) {
        guard let layoutManager else { return }
        let all = NSRange(location: 0, length: (string as NSString).length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        for link in links { layoutManager.addTemporaryAttribute(.backgroundColor, value: Theme.highlight, forCharacterRange: link) }
        for word in words where word.count > 1 {
            var from = 0
            while from < all.length {
                let found = (string as NSString).range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: all.length - from))
                guard found.location != NSNotFound else { break }
                layoutManager.addTemporaryAttribute(.backgroundColor, value: Theme.highlight, forCharacterRange: found)
                from = NSMaxRange(found)
            }
        }
    }
}
