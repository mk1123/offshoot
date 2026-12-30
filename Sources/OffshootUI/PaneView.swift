import AppKit
import OffshootStyle
import OffshootCore

/// One note, with its title above it. The title is also where the note is renamed.
final class PaneView: NSView, NSTextFieldDelegate {
    var file: String
    let part: Part
    /// The pane of the note whose overflow or points this one shows.
    private(set) weak var host: PaneView?
    /// Notes this pane has shown, for Back and Forward.
    var visited: [String]
    var position = 0
    /// Set while the user steps through the list, so that every note passed is not added to `visited`.
    var isBrowsing = false
    /// Whether this pane is below the one before it, in the same column. `PaneStrip` keeps this.
    var isStacked = false
    /// The pane this one goes with, when it takes only part of the column's width. Without it, or once that pane has nothing to its left, this pane is as wide as the column.
    weak var lead: PaneView?
    /// Where it is at `lead`: under its note, under what is to the left of its note, or itself there, where a page was.
    enum Spot: Int { case belowNote, belowPage, left }
    var spot = Spot.belowNote
    /// How much of the room this pane takes compared with the others (under a page or a note, compared with that page or note, which is 1; to the left of a note, `row` is its width there, as `web` is a page's): its column's width, its height in the column, and its web page's width beside the note.
    struct Shares: Equatable { var column: CGFloat = 1, row: CGFloat = 1, web: CGFloat = 1 }
    var shares = Shares()
    /// The web page shown to the left of this note.
    var web: WebPane?
    /// Whether the note is shown. A page opens alone, and its pane keeps the note it had. `peeking` shows a note only while the search steps through the list.
    enum NoteState { case shown, hidden, peeking }
    var noteState = NoteState.shown
    /// Set while a note is chosen to take the page's place. A note only peeked at then covers the page.
    var isReplacingPage = false
    let text = NoteTextView(usingTextLayoutManager: false)
    var onRename: ((String?) -> Void)?
    var onOverflow: (() -> Void)?
    var onBacklinks: (() -> Void)?
    var onPlace: (() -> Void)?
    var onPublish: (() -> Void)?
    var onLinked: (() -> Void)?, onGroups: (() -> Void)?, onFaded: (() -> Void)?, onLoose: (() -> Void)?, onWording: (() -> Void)?
    /// What is shown to the right of this note: linked notes, or what is behind a thought.
    var side: SidePanel?
    /// The width of the note beside its panel, where 1 is half.
    var sideShare: CGFloat = 1

    private let scroll = PaneScrollView()
    private let titleField = NSTextField()
    private let overflow = NSButton()
    private let links = NSButton()
    private let place = NSButton()
    /// Says that the website does not have the latest text, and opens the preview to publish it.
    private let website = NSButton()
    private let linked = NSButton(), groups = NSButton(), faded = NSButton(), loose = NSButton(), wording = NSButton()
    private let divider = HairlineView()
    private var title = ""

    init(file: String, textSize: CGFloat, beside host: PaneView? = nil, part: Part = .body) {
        self.file = file
        self.host = host
        self.part = part
        visited = [file]
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.paneMinWidth, height: 600))
        scroll.frame = bounds
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        text.frame = bounds
        scroll.documentView = text
        text.configure(size: textSize)

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.font = Theme.font(12)
        titleField.textColor = Theme.secondary
        titleField.lineBreakMode = .byTruncatingTail
        titleField.cell?.usesSingleLineMode = true
        titleField.delegate = self
        if part == .overflow { text.placeholder = "⇧⌘X moves writing here" }
        for (button, action, tip) in [(overflow, #selector(overflowClicked), "Show or hide the overflow (⌥/)"), (links, #selector(linksClicked), "List the notes that link here (⌥⌘B)"),
                                      (place, #selector(placeClicked), "Move this note (⇧⌘M)"), (website, #selector(websiteClicked), "Preview this note as a page. Nothing is public until you click Publish there."),
                                      (linked, #selector(linkedClicked), "Show what you wrote in the notes linked with this one (⌥⌘L)"), (groups, #selector(groupsClicked), "Show or hide the thoughts under your sentences"),
                                      (faded, #selector(fadedClicked), "Show or hide what you faded"), (loose, #selector(looseClicked), "Passages you haven’t written about"), (wording, #selector(wordingClicked), "Show or hide the other wording beside this one")] {
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.target = self
            button.action = action
            button.toolTip = tip
            button.isHidden = true
        }
        [scroll, titleField, overflow, links, place, website, linked, groups, faded, loose, wording, divider].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    var showsDivider = false { didSet { divider.isHidden = !showsDivider } }

    func setTitle(_ title: String) {
        self.title = title
        if !titleField.isEditable { titleField.stringValue = title }
    }

    /// How many words this note's overflow holds.
    func setOverflow(words: Int) {
        guard part != .points else { return }
        set(overflow, part == .overflow ? "Close  esc" : words == 0 ? "" : "\(words) \(words == 1 ? "word" : "words") in overflow")
    }

    /// How many notes link here.
    func setBacklinks(notes: Int) { set(links, part != .body ? "" : Backlinks.label(notes)) }

    func setLinked(notes: Int) { set(linked, part != .body ? "" : side != nil && side?.mode != .wording ? "Hide linked notes" : notes == 0 ? "" : "\(notes) linked note\(notes == 1 ? "" : "s")", Theme.accent) }
    func setGroups(_ label: String) { set(groups, label, Theme.accent) }
    func setWording(_ label: String) { set(wording, label, Theme.accent) }
    func setFaded(_ label: String) { set(faded, label) }
    func setLoose(_ count: Int) { set(loose, count == 0 ? "" : "\(count) passage\(count == 1 ? "" : "s") without a thought") }

    func setPlace(_ name: String) { set(place, part == .overflow ? "" : name) }

    /// Whether the website lacks what this note says now.
    func setUnpublished(_ isUnpublished: Bool) {
        guard website.isHidden == isUnpublished else { return }
        website.isHidden = !isUnpublished
        needsLayout = true
    }

    /// The whole label, or only its last word in a narrow pane.
    private static func websiteLabel(isShort: Bool) -> NSAttributedString {
        let label = NSMutableAttributedString(string: isShort ? "" : "Not on the website yet  ", attributes: [.font: Theme.font(11), .foregroundColor: Theme.secondary])
        label.append(NSAttributedString(string: "Publish", attributes: [.font: Theme.font(11), .foregroundColor: Theme.accent]))
        return label
    }

    private func set(_ button: NSButton, _ label: String, _ color: NSColor = Theme.secondary) {
        guard button.title != label || button.isHidden != label.isEmpty else { return }
        button.isHidden = label.isEmpty
        button.attributedTitle = NSAttributedString(string: label, attributes: [.font: Theme.font(11), .foregroundColor: color])
        needsLayout = true
    }

    @objc private func linkedClicked() { onLinked?() }
    @objc private func groupsClicked() { onGroups?() }
    @objc private func fadedClicked() { onFaded?() }
    @objc private func wordingClicked() { onWording?() }
    @objc private func looseClicked() { onLoose?() }
    @objc private func placeClicked() { onPlace?() }
    @objc private func websiteClicked() { onPublish?() }
    @objc private func linksClicked() { onBacklinks?() }

    @objc private func overflowClicked() { onOverflow?() }

    var clip: NSView { scroll.contentView }

    func setFocused(_ focused: Bool) { for view in [scroll, titleField, overflow, links, place, website, linked, groups, faded, loose, wording] as [NSView] { view.alphaValue = focused ? 1 : Theme.unfocusedAlpha } }

    var scrollOffset: CGFloat {
        get { scroll.contentView.bounds.minY }
        set {
            text.layoutManager?.ensureLayout(for: text.textContainer!)
            let most = max(0, text.frame.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, newValue), most)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    override func layout() {
        super.layout()
        let top = Theme.headerHeight
        scroll.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        text.fit(width: bounds.width)
        text.fit(height: scroll.contentView.bounds.height)
        let inset = text.textContainerInset.width
        var room: CGFloat = 0
        for button in [place, wording, linked, website, overflow, groups, loose, faded, links] where !button.isHidden {
            if button === website {
                let whole = Self.websiteLabel(isShort: false)
                website.attributedTitle = room + 16 + ceil(whole.size().width) + 104 < bounds.width - 2 * inset ? whole : Self.websiteLabel(isShort: true)
            }
            let width = ceil(button.attributedTitle.size().width) + 4
            // In a narrow pane the title goes first.
            guard room == 0 || room + width + 100 < bounds.width - 2 * inset else { button.frame = .zero; continue }
            room += (room == 0 ? 0 : 16) + width
            button.frame = NSRect(x: bounds.width - inset - room, y: 16, width: width, height: 18)
        }
        titleField.frame = NSRect(x: inset - 2, y: 16, width: bounds.width - 2 * inset + 4 - (room == 0 ? 0 : room + 12), height: 18)
        divider.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
    }

    // MARK: Rename

    func beginRename() {
        titleField.isEditable = true
        titleField.textColor = Theme.text
        window?.makeFirstResponder(titleField)
        (titleField.currentEditor() as? NSTextView)?.insertionPointColor = Theme.accent
    }

    private func endRename(_ new: String?) {
        guard titleField.isEditable else { return }
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.textColor = Theme.secondary
        titleField.stringValue = title
        onRename?(new)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline), #selector(NSResponder.insertTab): endRename(textView.string)
        case #selector(NSResponder.cancelOperation): endRename(nil)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) { endRename(titleField.stringValue) }
}

/// Sideways scrolling moves between panes, so it goes to the strip that holds them.
private final class PaneScrollView: NSScrollView {
    private var sideways = false

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        if sideways { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// The bar at the top of the pane in use. Clicks go through it.
final class FocusBar: NSView {
    static let height: CGFloat = 3
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        Theme.focusBar.setFill()
        bounds.fill()
    }
}

final class HairlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.hairline.setFill()
        bounds.fill()
    }
}
