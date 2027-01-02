#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit

protocol NoteTextOwner: AnyObject {
    /// Edits made in the view, in order.
    func noteText(_ view: NoteText, made edits: [(range: NSRange, text: String)])
    func noteText(_ view: NoteText, open target: String)
    func noteText(_ view: NoteText, open website: URL)
    func noteText(_ view: NoteText, search tag: String)
    func noteText(_ view: NoteText, undo isRedo: Bool)
    func noteText(_ view: NoteText, canUndo isRedo: Bool) -> Bool
    func noteTextMovedCaret(_ view: NoteText)
    func noteTextShowsBacklinks(_ view: NoteText)
    /// Returns true when Return ended the writing of a new version.
    func noteTextFinishes(_ view: NoteText) -> Bool
}

/// One note's text or its overflow. Selection, autocorrect and dictation are Apple's own.
final class NoteText: UITextView, UITextViewDelegate {
    weak var owner: NoteTextOwner?
    let part: Part
    let style = MarkdownStyle()
    private let marks = MarksView()
    private let highlight = HighlightView()
    /// The text whose versions are listed or being written.
    var passage: NSRange? { didSet { if passage != oldValue { highlight.setNeedsDisplay() } } }
    private lazy var history = NoteUndo(view: self)
    /// Height of the list of notes to link to, which lies over the text above the keyboard.
    var coveredByList: CGFloat = 0 { didSet { if coveredByList != oldValue { contentInset.bottom += coveredByList - oldValue; showCaret() } } }
    private var isShowing = false
    private var link: Link?
    private var website: URL?
    private var tappedTag: String?
    private lazy var tapRules = TapRules(view: self)
    /// How many notes link here, above the title. It lies beside this view and follows it, because a text view hides what is inside it from VoiceOver.
    private let links = UIButton(configuration: .plain())
    var backlinks = 0 { didSet { if backlinks != oldValue { nameLinks() } } }

    init(part: Part) {
        self.part = part
        // The older text system reports where each line is, which the underlines need.
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.usesFontLeading = false // else lines with words are higher than empty ones, and typing on an empty line moves the text below
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        backgroundColor = .clear
        tintColor = Theme.accent
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        smartQuotesType = .no
        smartDashesType = .no
        inlinePredictionType = .no // a prediction is put in the text before it is accepted
        delegate = self
        textStorage.delegate = style
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved), name: name, object: nil)
        }
        style.size = Self.textSize
        typingAttributes = style.body
        marks.owner = self
        addSubview(marks)
        highlight.owner = self
        insertSubview(highlight, at: 0)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = tapRules
        addGestureRecognizer(tap)
        links.isHidden = true
        links.accessibilityIdentifier = "backlinks"
        links.accessibilityHint = "Lists this note and the notes that link to it."
        links.addAction(UIAction { [weak self] _ in if let self { self.owner?.noteTextShowsBacklinks(self) } }, for: .primaryActionTriggered)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: NoteText, _) in
            view.style.size = Self.textSize
            view.restyle()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static var textSize: CGFloat { round(UIFontMetrics(forTextStyle: .body).scaledValue(for: 14)) }

    override var undoManager: UndoManager? { history }

    private func nameLinks() {
        links.isHidden = backlinks == 0
        links.configuration?.attributedTitle = AttributedString(Backlinks.label(backlinks), attributes: AttributeContainer([.font: Theme.font(12)]))
        links.configuration?.baseForegroundColor = Theme.secondary
        links.configuration?.contentInsets = .zero
        links.contentHorizontalAlignment = .leading
        setNeedsLayout()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if let superview { superview.insertSubview(links, aboveSubview: self) } else { links.removeFromSuperview() }
    }

    override var transform: CGAffineTransform { didSet { links.transform = transform } }

    /// The number scrolls away with the text, and fades before it reaches the clock.
    private func placeLinks(margin: CGFloat) {
        guard !links.isHidden else { return }
        let size = CGSize(width: max(44, links.intrinsicContentSize.width), height: 36)
        links.bounds.size = size
        links.center = CGPoint(x: center.x - bounds.width / 2 + margin + size.width / 2, y: center.y - bounds.height / 2 + 6 + size.height / 2 - contentOffset.y)
        links.alpha = min(1, max(0, 1 - contentOffset.y / 16))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let margin = max(24, (bounds.width - 640) / 2)
        let below = 120 + style.roomAtEnd(of: textStorage)
        let above: CGFloat = backlinks == 0 ? 16 : 44
        if textContainerInset.left != margin || textContainerInset.bottom != below || textContainerInset.top != above { textContainerInset = UIEdgeInsets(top: above, left: margin, bottom: below, right: margin) }
        let room = bounds.width - 2 * margin - 60
        if style.maxTitleWidth != room, room > 0 { style.maxTitleWidth = room; style.columnWidth = room + 60; restyle() }
        placeLinks(margin: margin)
        marks.frame = bounds
        marks.setNeedsDisplay()
        bringSubviewToFront(marks)
        highlight.frame = bounds
        highlight.setNeedsDisplay()
        sendSubviewToBack(highlight)
    }

    // MARK: The keyboard

    /// Leaves room under the text for the keyboard and the buttons above it, so the end of a note can be scrolled above them.
    @objc private func keyboardMoved(_ notification: Notification) {
        guard let window, let superview, let keyboard = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let isHiding = notification.name == UIResponder.keyboardWillHideNotification
        let bottom = superview.convert(CGPoint(x: 0, y: center.y + bounds.height / 2), to: window).y
        let covered = isHiding ? 0 : max(0, bottom - window.convert(keyboard, from: window.screen.coordinateSpace).minY - safeAreaInsets.bottom)
        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.contentInset.bottom = covered + self.coveredByList
            self.verticalScrollIndicatorInsets.bottom = covered
            if isHiding { self.contentOffset.y = min(self.contentOffset.y, max(-self.adjustedContentInset.top, self.contentSize.height + self.adjustedContentInset.bottom - self.bounds.height)) }
            self.showCaret()
        }
    }

    /// Scrolls just far enough that the line being written shows above the keyboard.
    private func showCaret() {
        guard isFirstResponder, contentInset.bottom > 0, selectedRange.length == 0, !isDragging, !isDecelerating, let position = selectedTextRange?.end else { return }
        let caret = caretRect(for: position)
        guard caret.minY.isFinite, caret.maxY.isFinite else { return }
        let top = contentOffset.y + adjustedContentInset.top, bottom = contentOffset.y + bounds.height - adjustedContentInset.bottom
        if caret.maxY + 12 > bottom { contentOffset.y += caret.maxY + 12 - bottom } else if caret.minY < top { contentOffset.y = max(-adjustedContentInset.top, caret.minY - 12) }
    }

    // MARK: Showing text

    func show(_ content: Content) {
        isShowing = true
        style.setSpans([], in: "")
        textStorage.setAttributedString(NSAttributedString(string: content.text, attributes: style.body))
        style.setSpans(content.spans, in: content.text)
        style.edits = []
        style.applyAll(to: textStorage)
        isShowing = false
        marks.setNeedsDisplay()
    }

    func restyle() {
        style.applyAll(to: textStorage)
        matchTyping()
        marks.setNeedsDisplay()
        setNeedsLayout()
    }

    /// Makes only the edit that turns what is shown into `content`, so the caret stays where it was.
    func change(to content: Content) {
        let old = text as NSString, new = content.text as NSString
        isShowing = true
        defer { isShowing = false; marks.setNeedsDisplay() }
        if !Content.isSame(old, content.text as NSString) {
            let edit = Content.difference(old, new), caret = selectedRange
            textStorage.replaceCharacters(in: edit.old, with: new.substring(with: edit.new))
            style.styleEdits(in: textStorage)
            let moved = caret.location >= NSMaxRange(edit.old) ? caret.location + new.length - old.length : min(caret.location, edit.old.location)
            selectedRange = NSRange(location: max(0, min(moved, new.length)), length: 0)
        }
        style.edits = []
        guard style.spans != content.spans else { return }
        style.setSpans(content.spans, in: content.text)
        restyle()
    }

    // MARK: Typing

    /// Set during a paste, whose words were not typed.
    private(set) var isPasting = false
    override func paste(_ sender: Any?) { isPasting = true; super.paste(sender); isPasting = false }
    override func paste(itemProviders: [NSItemProvider]) { isPasting = true; super.paste(itemProviders: itemProviders); isPasting = false }

    func textViewDidChange(_ textView: UITextView) {
        guard !isShowing else { return }
        if markedTextRange == nil { style.styleEdits(in: textStorage) }
        let edits = style.edits
        style.edits = []
        if !edits.isEmpty { owner?.noteText(self, made: edits) }
        matchTyping()
        showCaret()
        marks.setNeedsDisplay()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isShowing else { return }
        matchTyping()
        owner?.noteTextMovedCaret(self)
        showCaret()
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText new: String) -> Bool {
        if new == "\n", markedTextRange == nil, owner?.noteTextFinishes(self) == true { return false }
        guard markedTextRange == nil, let change = new == "\n" ? Lists.newline(in: text, selection: range) : Lists.deletion(in: text, of: range, with: new) else { return true }
        make(change)
        return false
    }

    func indent(inward: Bool) {
        if let change = Lists.shift(in: text, selection: selectedRange, inward: inward) { make(change) }
    }

    /// Whether the line at the caret, or the lines selected, can move in or out.
    func canIndent(inward: Bool) -> Bool { Lists.shift(in: text, selection: selectedRange, inward: inward)?.edits.isEmpty == false }

    /// Puts marks around the selected words, or takes them away.
    func toggle(_ mark: String, older: String? = nil) {
        guard selectedRange.length > 0 else { return }
        make(Emphasis.toggled(mark, older: older, in: text, at: selectedRange))
    }

    private func make(_ change: Lists.Change) {
        guard !change.edits.isEmpty else { return }
        for edit in change.edits { textStorage.replaceCharacters(in: edit.range, with: edit.text) }
        selectedRange = change.selection
        textViewDidChange(self)
        scrollRangeToVisible(selectedRange)
    }

    private func matchTyping() {
        var attributes = style.body
        let caret = selectedRange.location
        if caret > 0, caret <= textStorage.length, (text as NSString).character(at: caret - 1) != 10 {
            for key in [NSAttributedString.Key.font, .paragraphStyle, .baselineOffset] { attributes[key] = textStorage.attribute(key, at: caret - 1, effectiveRange: nil) }
        }
        typingAttributes = attributes
    }

    // MARK: Links

    /// Whether a touch is ours: on a link, or below the text.
    fileprivate func takesTap(_ touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        (link, website, tappedTag) = (nil, nil, nil)
        if isBelowText(point) { return true }
        let place = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard textStorage.length > 0 else { return false }
        let glyph = layoutManager.glyphIndex(for: place, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).insetBy(dx: -6, dy: -6).contains(place) else { return false }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        link = Links.all(in: text).first { NSLocationInRange(index, $0.range) }
        if link == nil { website = MarkdownStyle.website(at: index, in: text) }
        if link == nil, website == nil { tappedTag = MarkdownStyle.tag(at: index, in: text) }
        return link != nil || website != nil || tappedTag != nil
    }

    private func isBelowText(_ point: CGPoint) -> Bool { point.y > textContainerInset.top + layoutManager.usedRect(for: textContainer).maxY + style.roomAtEnd(of: textStorage) }

    /// Opens the link tapped. A tap in the empty space below the text goes to its end; UIKit would go to the start.
    @objc private func tapped() {
        if let link { owner?.noteText(self, open: link.target); return }
        if let website { owner?.noteText(self, open: website); return }
        if let tappedTag { owner?.noteText(self, search: tappedTag); return }
        becomeFirstResponder()
        selectedRange = NSRange(location: Place.writingEnd(of: text), length: 0)
    }

    // MARK: Marks

    fileprivate func drawHighlight() {
        guard let passage, NSMaxRange(passage) <= textStorage.length else { return }
        let passages = PassageMarks(layout: layoutManager, container: textContainer, origin: CGPoint(x: textContainerInset.left, y: textContainerInset.top), style: style, storage: textStorage)
        Theme.passage.setFill()
        for line in passages.lines(of: passage) {
            UIBezierPath(roundedRect: CGRect(x: line.rect.minX - 3, y: round(line.baseline - style.size * 1.08), width: line.rect.width + 6, height: round(style.size * 1.5)), cornerRadius: 4).fill()
        }
    }

    fileprivate func drawMarks() {
        let passages = PassageMarks(layout: layoutManager, container: textContainer, origin: CGPoint(x: textContainerInset.left, y: textContainerInset.top), style: style, storage: textStorage)
        let area = bounds.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
        let visible = layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(forBoundingRect: area, in: textContainer), actualGlyphRange: nil)
        passages.drawMarginLines()
        passages.drawVersions(in: visible)
        passages.drawLinkTitles(in: visible)
        passages.drawPictures(in: bounds)
    }
}

/// Rules for our own tap. They are kept out of the text view because a scroll view is also the delegate of its scrolling gesture,
/// so rules written there would decide which drags may scroll.
private final class TapRules: NSObject, UIGestureRecognizerDelegate {
    private weak var view: NoteText?
    init(view: NoteText) { self.view = view }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { view?.takesTap(touch) ?? false }

    /// UIKit adds its own taps when editing starts, so they are made to wait here and not once at the beginning.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other !== gesture && !(other is UIPanGestureRecognizer) && !(other is UILongPressGestureRecognizer)
    }
}

/// Covers only what is on screen, so a long note does not need a large image.
private final class MarksView: UIView {
    weak var owner: NoteText?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        guard let owner else { return }
        UIGraphicsGetCurrentContext()?.translateBy(x: -frame.minX, y: -frame.minY)
        owner.drawMarks()
    }
}

/// The highlight behind the letters.
private final class HighlightView: UIView {
    weak var owner: NoteText?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        UIGraphicsGetCurrentContext()?.translateBy(x: -frame.minX, y: -frame.minY)
        owner?.drawHighlight()
    }
}

/// Shaking the phone, the three-finger swipe and ⌘Z all ask the text view's undo manager. This one passes them to the note's own history.
private final class NoteUndo: UndoManager {
    private weak var view: NoteText?
    init(view: NoteText) { self.view = view; super.init() }

    private func can(_ isRedo: Bool) -> Bool { MainActor.assumeIsolated { view.map { $0.owner?.noteText($0, canUndo: isRedo) ?? false } ?? false } }
    private func run(_ isRedo: Bool) { MainActor.assumeIsolated { if let view { view.owner?.noteText(view, undo: isRedo) } } }

    override var canUndo: Bool { can(false) }
    override var canRedo: Bool { can(true) }
    override func undo() { run(false) }
    override func redo() { run(true) }
    override func registerUndo(withTarget target: Any, selector: Selector, object: Any?) {}
}
#endif
