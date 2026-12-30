import AppKit
import OffshootCore
import OffshootStyle

/// The number beside a thought, which says how much is behind it.
enum Badge {
    static func size(_ count: Int) -> NSSize { NSSize(width: count > 9 ? 26 : 20, height: 18) }
    static func draw(_ count: Int, in frame: NSRect) {
        Theme.selectedRow.setFill()
        NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
        let label = NSAttributedString(string: "\(count)", attributes: [.font: Theme.font(11), .foregroundColor: Theme.accent]), size = label.size()
        label.draw(at: NSPoint(x: frame.midX - size.width / 2, y: round(frame.midY - size.height / 2)))
    }
}

/// One thing in the panel.
struct SideRow {
    enum Look { case title, heading, thought, quote, hint, link }
    let look: Look, text: String
    var count = 0
    /// Said below it in small letters.
    var detail = ""
    var isOn = false
    var isFaint = false
    /// Whether it can be chosen, to be written about.
    var isChoice = false
    var press: (() -> Void)?
    var pressCount: (() -> Void)?
    var remove: (() -> Void)?
}

/// What is shown to the right of a note: his thoughts in the notes linked with it, what is behind one thought, or the page a passage is from.
final class SidePanel: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    enum Mode: Equatable { case linked, behind(file: String, id: String), loose(file: String), page, wording }
    enum Pick: Equatable { case line(OwnThought), passage(Quote) }

    var mode = Mode.linked
    /// Where Back goes from a page.
    var before = Mode.linked
    /// What the next sentence will be about, in the order chosen.
    var chosen: [Pick] = []
    var showsOnlyUnused = false
    /// Which version of the note he went to here. Without one, it is the version the new wording was started from.
    var wordingPicked: Int?
    var onStep: ((Int) -> Void)?
    private(set) var web: WebPane?

    var onFind: (() -> Void)?
    var onButton: (() -> Void)?
    var onEscape: (() -> Void)?
    /// A letter was typed with thoughts chosen.
    var onType: ((String) -> Void)?
    var onFocus: (() -> Void)?

    let field = NSTextField()
    let sheet = SideSheet()
    private let title = NSTextField(labelWithString: ""), button = NSButton(), about = NSTextField(wrappingLabelWithString: "")
    private let bar = NSTextField(labelWithString: ""), line = HairlineView(), divider = HairlineView()
    private let scroll = NSScrollView()
    /// The old wording of the note, to read and copy from while the new one is written.
    let wording = NoteTextView(usingTextLayoutManager: false)
    private let wordingScroll = NSScrollView()
    private var worded: Content?, wordingTitle = ""
    private let earlier = NSButton(), later = NSButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wordingScroll.documentView = wording
        wordingScroll.drawsBackground = false
        wordingScroll.hasVerticalScroller = true
        wordingScroll.scrollerStyle = .overlay
        wordingScroll.autohidesScrollers = true
        wordingScroll.automaticallyAdjustsContentInsets = false
        wordingScroll.isHidden = true
        wordingScroll.alphaValue = Theme.unfocusedAlpha
        addSubview(wordingScroll)
        for (step, name, action, help) in [(earlier, "chevron.left", #selector(earlierClicked), "Earlier wording (⌥K here)"), (later, "chevron.right", #selector(laterClicked), "Later wording (⌥J here)")] {
            step.image = NSImage(systemSymbolName: name, accessibilityDescription: help)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            step.isBordered = false
            step.setButtonType(.momentaryChange)
            step.contentTintColor = Theme.accent
            step.toolTip = help
            (step.target, step.action, step.isHidden) = (self, action, true)
            addSubview(step)
        }
        scroll.documentView = sheet
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        for label in [title, bar] { label.font = Theme.font(12); label.lineBreakMode = .byTruncatingTail }
        title.textColor = Theme.secondary
        bar.textColor = Theme.accent
        about.font = Theme.font(14)
        about.textColor = Theme.text
        about.maximumNumberOfLines = 3
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        (button.target, button.action) = (self, #selector(buttonClicked))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.font(14)
        field.textColor = Theme.text
        field.placeholderAttributedString = NSAttributedString(string: "Find in these thoughts", attributes: [.font: Theme.font(14), .foregroundColor: Theme.faint])
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        [scroll, title, button, bar, field, about, line, divider].forEach(addSubview)
        sheet.onType = { [weak self] in if self?.chosen.isEmpty == false { self?.onType?($0) } else { Beep.play() } }
        sheet.onEscape = { [weak self] in self?.onEscape?() }
        sheet.onLeaveTop = { [weak self] in if let self, !self.field.isHidden { self.activate() } }
        sheet.onFocus = { [weak self] in self?.onFocus?() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    var showsDivider = false { didSet { divider.isHidden = !showsDivider } }
    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    func activate() {
        guard mode == .linked else { window?.makeFirstResponder(mode == .page ? web?.page : mode == .wording ? wording : sheet); return }
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = Theme.accent
    }

    func show(_ rows: [SideRow], title: String, button: String) {
        setWeb(nil)
        label(title, button)
        bar.stringValue = chosen.isEmpty ? "" : "\(chosen.count) selected. Type what \(chosen.count > 1 ? "they add up to" : "you make of it")."
        field.isHidden = mode != .linked
        sheet.words = mode == .linked ? field.stringValue : ""
        sheet.rows = rows
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func show(wording content: Content, size: CGFloat, title: String, hasOthers: Bool) {
        guard wordingScroll.isHidden || worded != content || wordingTitle != title else { return } // it is asked for after each pause in typing
        wordingTitle = title
        setWeb(nil)
        label(title, "Close  esc")
        bar.stringValue = ""
        field.isHidden = true
        scroll.isHidden = true
        wordingScroll.isHidden = false
        (earlier.isHidden, later.isHidden) = (!hasOthers, !hasOthers)
        if worded != content {
            if worded == nil { wording.configure(size: size); wording.isEditable = false; wording.isContinuousSpellCheckingEnabled = false; wording.delegate = self }
            worded = content
            wording.show(content)
        }
        needsLayout = true
    }

    func textViewDidChangeSelection(_ notification: Notification) { if window?.firstResponder === wording { onFocus?() } }
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation) else { return false }
        onEscape?()
        return true
    }
    override func keyDown(with event: NSEvent) { if mode == .wording, event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) } }

    /// Shows a page, with the thought it is behind above it.
    func show(_ page: WebPane, about words: String) {
        setWeb(page)
        label(page.title.isEmpty ? page.url.host() ?? "" : page.title, "Back  esc")
        about.stringValue = words
        bar.stringValue = ""
        field.isHidden = true
        needsLayout = true
    }

    func retitle(_ name: String) { if mode == .page { title.stringValue = name } }

    private func setWeb(_ page: WebPane?) {
        guard web !== page else { return }
        web?.removeFromSuperview()
        web = page
        if let page { page.showsHeader = false; addSubview(page) }
        scroll.isHidden = page != nil
        about.isHidden = page == nil
    }

    private func label(_ name: String, _ action: String) {
        title.stringValue = name
        button.isHidden = action.isEmpty
        button.attributedTitle = NSAttributedString(string: action, attributes: [.font: Theme.font(11), .foregroundColor: Theme.accent])
        scroll.isHidden = web != nil
        about.isHidden = web == nil
        if mode != .wording { wordingScroll.isHidden = true } // hiding it takes the keyboard away from it
        (earlier.isHidden, later.isHidden) = (true, true)
    }

    @objc private func buttonClicked() { onButton?() }
    @objc private func earlierClicked() { onStep?(-1) }
    @objc private func laterClicked() { onStep?(1) }

    override func layout() {
        super.layout()
        if !wordingScroll.isHidden { wording.fit(width: bounds.width) }
        let side = wordingScroll.isHidden ? max(Theme.minMargin, floor((bounds.width - SideSheet.widest) / 2)) : wording.textContainerInset.width, width = max(0, bounds.width - 2 * side)
        let room = button.isHidden ? 0 : ceil(button.attributedTitle.size().width) + 4
        button.frame = NSRect(x: bounds.width - side - room, y: 16, width: room, height: 18)
        title.frame = NSRect(x: side - 2, y: 16, width: max(0, width - room - 12), height: 18)
        if !earlier.isHidden { // right after the words they change
            let end = title.frame.minX + min(title.frame.width - 52, ceil(title.sizeThatFits(NSSize(width: 1000, height: 18)).width)) + 6
            title.frame.size.width = end - 6 - title.frame.minX
            earlier.frame = NSRect(x: end, y: 13, width: 24, height: 24)
            later.frame = NSRect(x: end + 24, y: 13, width: 24, height: 24)
        }
        var top = Theme.headerHeight
        if !field.isHidden {
            field.frame = NSRect(x: side - 2, y: top, width: width + 4, height: 20)
            top += 30
        }
        if !bar.stringValue.isEmpty {
            bar.frame = NSRect(x: side - 2, y: top + 4, width: width + 4, height: 18)
            top += 28
        }
        bar.isHidden = bar.stringValue.isEmpty
        if web != nil {
            let height = min(66, ceil(about.sizeThatFits(NSSize(width: width, height: 1000)).height))
            about.frame = NSRect(x: side - 2, y: top - 6, width: width + 4, height: height)
            top += height + 8
        }
        line.isHidden = field.isHidden && web == nil
        line.frame = NSRect(x: web == nil ? side : 0, y: top - 1, width: web == nil ? width : bounds.width, height: 1)
        divider.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        let rest = NSRect(x: showsDivider ? 1 : 0, y: top, width: max(0, bounds.width - (showsDivider ? 1 : 0)), height: max(0, bounds.height - top))
        web?.frame = rest
        wordingScroll.frame = rest
        if !wordingScroll.isHidden { wording.fit(width: rest.width); wording.fit(height: rest.height) }
        scroll.frame = rest
        sheet.fit(width: rest.width, height: rest.height)
    }

    // MARK: Finding

    func controlTextDidBeginEditing(_ notification: Notification) { onFocus?() }
    func controlTextDidChange(_ notification: Notification) { onFind?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown), #selector(NSResponder.insertTab): window?.makeFirstResponder(sheet); sheet.move(0)
        case #selector(NSResponder.insertNewline): window?.makeFirstResponder(sheet); sheet.move(0); sheet.pressCursor()
        case #selector(NSResponder.cancelOperation):
            if field.stringValue.isEmpty { onEscape?() } else { field.stringValue = ""; onFind?() }
        default: return false
        }
        return true
    }
}

/// The rows of the panel. ↑ and ↓ go through what can be chosen, Return chooses, and letters start a sentence about it.
final class SideSheet: NSView {
    static let widest: CGFloat = 620
    var rows: [SideRow] = [] { didSet { measured = 0 } }
    /// What is looked for, which is marked in the rows.
    var words = ""
    var onType: ((String) -> Void)?, onEscape: (() -> Void)?, onLeaveTop: (() -> Void)?, onFocus: (() -> Void)?
    private(set) var frames: [NSRect] = []
    private var texts: [NSAttributedString] = []
    private var measured: CGFloat = 0
    private var cursor: Int? { didSet { needsDisplay = true } }
    private static let pad: CGFloat = 5

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { onFocus?(); needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

    private func text(_ row: SideRow) -> NSAttributedString {
        let isSmall = row.look == .heading || row.look == .hint, size: CGFloat = isSmall ? 12 : 14
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = round(size * Theme.lineHeight)
        style.maximumLineHeight = style.minimumLineHeight
        let color = switch row.look {
        case .heading, .link: Theme.accent
        case .quote, .hint: Theme.secondary
        case .title, .thought: row.isFaint ? Theme.secondary : Theme.text
        }
        let font = Theme.font(size, row.look == .title ? .semibold : .regular)
        let found = NSMutableAttributedString(string: row.text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .baselineOffset: 3])
        if !row.detail.isEmpty { found.append(NSAttributedString(string: "\n" + row.detail, attributes: [.font: Theme.font(11), .foregroundColor: Theme.secondary, .paragraphStyle: style, .baselineOffset: 3])) }
        return found
    }

    func fit(width: CGFloat, height: CGFloat) {
        guard width > 0 else { return }
        if measured != width {
            measured = width
            let side = max(Theme.minMargin, floor((width - Self.widest) / 2)), column = max(40, width - 2 * side)
            texts = rows.map(text)
            var y: CGFloat = 8
            frames = zip(rows, texts).map { row, text in
                if row.look == .heading { y += 12 }
                let inner = column - (row.look == .quote ? 14 : 0) - (row.count > 0 ? 30 : 0)
                let height = ceil(text.boundingRect(with: NSSize(width: inner, height: 100_000), options: .usesLineFragmentOrigin).height)
                let frame = NSRect(x: side - 8, y: y, width: column + 16, height: height + (row.isChoice ? 2 * Self.pad : 2))
                y = frame.maxY + (row.look == .title ? 10 : row.look == .quote ? 10 : 3)
                return frame
            }
            if let old = cursor, !rows.indices.contains(old) || !rows[old].isChoice { cursor = nil }
            needsDisplay = true
        }
        setFrameSize(NSSize(width: width, height: max(height, (frames.last?.maxY ?? 0) + height * 0.3)))
    }

    /// Where the text of a row is drawn.
    private func textFrame(_ index: Int) -> NSRect {
        let row = rows[index], frame = frames[index], bar: CGFloat = row.look == .quote ? 14 : 0
        return NSRect(x: frame.minX + 8 + bar, y: frame.minY + (row.isChoice ? Self.pad : 0), width: frame.width - 16 - bar - (row.count > 0 ? 30 : 0), height: frame.height)
    }

    /// The boxes behind what is looked for in a row, one for each line it is on. A background colour in the text would sit too high, because the lines are taller than the letters.
    func marks(_ index: Int) -> [NSRect] {
        guard !words.isEmpty, rows[index].look == .thought, texts.indices.contains(index) else { return [] }
        let area = textFrame(index), text = rows[index].text as NSString, line = round(14 * Theme.lineHeight)
        let storage = NSTextStorage(attributedString: texts[index]), layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: area.width, height: 100_000))
        container.lineFragmentPadding = 0
        layout.usesFontLeading = false
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var boxes: [NSRect] = [], from = 0
        while from < text.length {
            let place = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: text.length - from))
            guard place.location != NSNotFound, place.length > 0 else { break }
            let glyphs = layout.glyphRange(forCharacterRange: place, actualCharacterRange: nil)
            layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                boxes.append(NSRect(x: area.minX + rect.minX - 1, y: area.minY + floor(rect.midY / line) * line + 3, width: rect.width + 2, height: 18))
            }
            from = NSMaxRange(place)
        }
        return boxes
    }

    private func badge(_ index: Int) -> NSRect {
        let size = Badge.size(rows[index].count), frame = frames[index]
        return NSRect(x: frame.maxX - 8 - size.width, y: frame.minY + (rows[index].isChoice ? Self.pad : 0) + 2, width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard frames.count == rows.count else { return }
        for (index, row) in rows.enumerated() where frames[index].intersects(dirtyRect) {
            let frame = frames[index], box = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            if row.isOn { Theme.selectedRow.setFill(); box.fill(); Theme.focusBar.setStroke(); box.stroke() }
            else if index == cursor, window?.firstResponder === self { Theme.underline.setStroke(); box.stroke() }
            let bar: CGFloat = row.look == .quote ? 14 : 0
            if bar > 0 { Theme.hairline.setFill(); NSRect(x: frame.minX + 8, y: frame.minY + 2, width: 2, height: frame.height - 4).fill() }
            Theme.highlight.setFill()
            for mark in marks(index) { NSBezierPath(roundedRect: mark, xRadius: 3, yRadius: 3).fill() }
            texts[index].draw(with: textFrame(index), options: .usesLineFragmentOrigin)
            if row.count > 0 { Badge.draw(row.count, in: badge(index)) }
        }
    }

    private func row(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return frames.firstIndex { $0.contains(point) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let index = row(at: event) else { return }
        let row = rows[index]
        if row.count > 0, badge(index).insetBy(dx: -5, dy: -4).contains(convert(event.locationInWindow, from: nil)) { row.pressCount?(); return }
        if row.isChoice { cursor = index }
        row.press?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let index = row(at: event), let remove = rows[index].remove else { return nil }
        let menu = NSMenu()
        menu.addItem(ActionItem("Remove from This Thought", remove))
        return menu
    }

    override func resetCursorRects() {
        for (row, frame) in zip(rows, frames) where row.press != nil { addCursorRect(frame, cursor: .pointingHand) }
    }

    /// Moves to the next thing that can be chosen; with 0, to the first when none is chosen yet.
    func move(_ step: Int) {
        let choices = rows.indices.filter { rows[$0].isChoice }
        guard !choices.isEmpty else { return }
        let now = cursor.flatMap(choices.firstIndex)
        if step < 0, now == 0 || now == nil { cursor = nil; onLeaveTop?(); return }
        let next = now.map { min($0 + step, choices.count - 1) } ?? 0
        cursor = choices[next]
        scrollToVisible(frames[choices[next]].insetBy(dx: 0, dy: -40))
    }

    func pressCursor() { if let cursor, rows.indices.contains(cursor) { rows[cursor].press?() } else { Beep.play() } }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: move(1)
        case 126: move(-1)
        case 36, 76: pressCursor()
        case 48: onLeaveTop?()
        case 53: onEscape?()
        case 116, 121, 115, 119: super.keyDown(with: event)
        default: if let typed = Typed.letters(event) { onType?(typed) } else { Beep.play() }
        }
    }
}
