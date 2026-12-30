import AppKit
import OffshootStyle
import OffshootCore

/// The places above the list as icons, which say their names when pointed at, and a button for all notes. A click shows a place, and notes dragged onto it move there.
final class PlaceBar: NSView {
    static let height: CGFloat = 42
    static let dragged = NSPasteboard.PasteboardType("com.mkhattar.offshoot.note")

    var onChoose: ((Listing) -> Void)?
    var onDrop: ((_ files: [String], Place) -> Void)?
    /// What the list shows, or nil for what a search found.
    var shown: Listing? { didSet { if shown != oldValue { needsDisplay = true } } }
    /// The place that notes are being dragged over.
    private(set) var target: Place? { didSet { if target != oldValue { needsDisplay = true } } }
    private let line = HairlineView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([Self.dragged])
        addSubview(line)
        for listing in Listing.allCases {
            let name = PlaceName(listing)
            name.onPress = { [weak self] in self?.onChoose?(listing) }
            name.isShown = { [weak self] in self?.shown == listing }
            addSubview(name)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    private var names: [PlaceName] { subviews.compactMap { $0 as? PlaceName } }

    override func layout() {
        super.layout()
        line.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        // All notes are no place, so their button is apart, and nothing is moved there.
        let button = NSRect(x: bounds.width - 36, y: 8, width: 28, height: 26), end = button.minX - 4
        names.last?.frame = button
        let names = names.dropLast()
        // A narrow list gets less room around the icons.
        let width = min(36, floor((end - 8) / CGFloat(names.count)))
        for (index, name) in names.enumerated() { name.frame = NSRect(x: 8 + CGFloat(index) * width, y: 8, width: width, height: 26) }
    }

    override func draw(_ dirtyRect: NSRect) {
        for name in names {
            let isOn = target.map { name.listing.place == $0 } ?? (name.listing == shown)
            if isOn {
                Theme.selectedRow.setFill()
                NSBezierPath(roundedRect: name.frame, xRadius: 6, yRadius: 6).fill()
            }
            let color = isOn && target != nil ? Theme.accent : isOn ? Theme.text : Theme.secondary
            if let icon = name.listing.icon(color) {
                icon.draw(in: NSRect(x: round(name.frame.midX - icon.size.width / 2), y: round(name.frame.midY - icon.size.height / 2), width: icon.size.width, height: icon.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }

    func frame(of place: Place) -> NSRect { names.first { $0.listing == .place(place) }!.frame }

    // MARK: Dropping notes

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        target = names.first { $0.frame.insetBy(dx: 0, dy: -8).contains(point) }?.listing.place
        return target == nil ? [] : .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { target = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { target = nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard draggingUpdated(sender) == .move, let place = target else { return false }
        target = nil
        let files = (sender.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: Self.dragged) }
        guard !files.isEmpty else { return false }
        onDrop?(files, place)
        return true
    }
}

private extension Listing {
    func icon(_ color: NSColor) -> NSImage? {
        let name = switch place {
        case nil: "square.stack"
        case .journal: "calendar"
        case .reading: "book"
        case .ideas: "lightbulb"
        case .essays: "doc.text"
        case .lists: "list.bullet"
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: title)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular).applying(.init(paletteColors: [color])))
    }
}

/// Where one icon can be clicked. The bar draws it.
private final class PlaceName: NSView {
    let listing: Listing
    var onPress: (() -> Void)?, isShown: (() -> Bool)?
    init(_ listing: Listing) {
        self.listing = listing
        super.init(frame: .zero)
        toolTip = "\(listing.title): \(listing.about) (⌘\(Listing.allCases.firstIndex(of: listing)! + 1))"
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { listing.title }
    override func accessibilityValue() -> Any? { isShown?() == true ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}

/// A box over the window that moves a note. One letter chooses a place.
final class PlacePicker: NSView {
    /// Called when it should go away. `returnsFocus` is false when the keyboard has moved elsewhere already.
    var onClose: ((_ place: Place?, _ returnsFocus: Bool) -> Void)?
    let list = ChoiceList()
    private let card = CardView(), heading = NSTextField(labelWithString: ""), line = HairlineView()

    init(moving title: String, from current: Place?) {
        super.init(frame: .zero)
        heading.stringValue = title
        heading.font = Theme.font(14)
        heading.textColor = Theme.secondary
        heading.lineBreakMode = .byTruncatingTail
        list.show(Place.allCases.map { .init(title: "\($0.key.uppercased())  \($0.title)", detail: $0 == current ? "it’s here now" : $0.about) })
        list.onAccept = { [weak self] in self?.accept() }
        [heading, line, list].forEach(card.addSubview)
        addSubview(card)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private func accept() { onClose?(Place.allCases[list.index], true) }

    override func layout() {
        super.layout()
        let width = min(bounds.width - 48, 440), top: CGFloat = 48
        card.frame = NSRect(x: round((bounds.width - width) / 2), y: round(min(120, bounds.height / 6)), width: width, height: top + list.height)
        heading.frame = NSRect(x: 18, y: 15, width: width - 36, height: 20)
        line.frame = NSRect(x: 0, y: top - 1, width: width, height: 1)
        list.frame = NSRect(x: 0, y: top, width: width, height: list.height)
    }

    override func mouseDown(with event: NSEvent) { onClose?(nil, true) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125, 48: list.move(by: 1)
        case 126: list.move(by: -1)
        case 36, 76: accept()
        case 53: onClose?(nil, true)
        default:
            guard let place = Place.allCases.first(where: { $0.key == event.charactersIgnoringModifiers?.lowercased() }) else { return Beep.play() }
            onClose?(place, true)
        }
    }

    /// Another command's shortcut closes the box, and the command then runs on what was there before.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, !event.modifierFlags.intersection([.command, .control]).isEmpty { onClose?(nil, true) }
        return false
    }

    /// The keyboard went elsewhere.
    override func resignFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in if let self, self.superview != nil, self.window?.firstResponder !== self { self.onClose?(nil, false) } }
        return true
    }
}

/// Says briefly what a command did, where nothing on screen shows it.
final class Toast: NSView {
    private let card = CardView(), label = NSTextField(labelWithString: "")
    private var timer: Timer?
    var text: String { isHidden ? "" : label.stringValue }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = Theme.font(13)
        label.textColor = Theme.text
        card.addSubview(label)
        addSubview(card)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String) {
        label.stringValue = text
        label.sizeToFit()
        card.frame = NSRect(x: 40, y: 40, width: label.frame.width + 32, height: 38)
        label.setFrameOrigin(NSPoint(x: 16, y: round((38 - label.frame.height) / 2)))
        setFrameSize(NSSize(width: card.frame.width + 80, height: 118)) // with room for the shadow
        isHidden = false
        superview?.needsLayout = true
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text])
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.isHidden = true }
    }
}
