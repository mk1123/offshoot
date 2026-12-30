import AppKit
import OffshootStyle
import OffshootCore

/// Rows to choose from, such as those of the `[[` list.
final class ChoiceList: NSView {
    static let rowHeight: CGFloat = 32
    static let padding: CGFloat = 6

    /// A new row makes something, or is no ordinary choice, and is drawn in the accent colour.
    struct Row: Equatable { var title: String, detail = "", isNew = false, keys = "", isOff = false }

    var onAccept: (() -> Void)?
    private(set) var choices: [Row] = []
    private(set) var index = 0

    var height: CGFloat { choices.isEmpty ? 0 : CGFloat(choices.count) * Self.rowHeight + 2 * Self.padding }

    override var isFlipped: Bool { true }

    func show(_ choices: [Row]) {
        self.choices = choices
        index = 0
        needsDisplay = true
    }

    func move(by step: Int) {
        guard !choices.isEmpty else { return }
        index = (index + step + choices.count) % choices.count
        needsDisplay = true
    }

    private func rect(_ row: Int) -> NSRect {
        NSRect(x: Self.padding, y: Self.padding + CGFloat(row) * Self.rowHeight,
               width: bounds.width - 2 * Self.padding, height: Self.rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (row, choice) in choices.enumerated() {
            let rect = rect(row)
            if row == index {
                Theme.selectedRow.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            }
            var inner = rect.insetBy(dx: 12, dy: 0)
            if !choice.keys.isEmpty {
                let keys = NSAttributedString(string: choice.keys, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: choice.isOff ? Theme.faint : Theme.secondary]), size = keys.size()
                keys.draw(at: NSPoint(x: inner.maxX - ceil(size.width), y: rect.minY + round((rect.height - size.height) / 2)))
                inner.size.width -= ceil(size.width) + 12
            }
            let used = draw(choice.title, size: 13, weight: .medium, color: choice.isOff ? Theme.faint : choice.isNew ? Theme.accent : Theme.text, in: inner)
            var rest = inner
            rest.origin.x += used + 12
            rest.size.width -= used + 12
            if rest.width > 60 { _ = draw(choice.detail, size: 12, weight: .regular, color: choice.isOff ? Theme.faint : Theme.secondary, in: rest) }
        }
    }

    private func draw(_ text: String, size: CGFloat, weight: Theme.Weight, color: NSColor, in rect: NSRect) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.allowsDefaultTighteningForTruncation = false // squeezed letters would not line up with the rows around them
        let string = NSAttributedString(string: text, attributes: [
            .font: Theme.font(size, weight), .foregroundColor: color, .paragraphStyle: paragraph,
        ])
        let measured = string.size()
        let height = ceil(measured.height)
        string.draw(with: NSRect(x: rect.minX, y: rect.minY + round((rect.height - height) / 2), width: rect.width, height: height),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return min(ceil(measured.width), rect.width)
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with event: NSEvent) { select(at: event) }

    override func mouseDown(with event: NSEvent) { select(at: event) }

    override func mouseUp(with event: NSEvent) { if select(at: event) { onAccept?() } }

    @discardableResult private func select(at event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        guard let row = choices.indices.first(where: { rect($0).contains(point) }) else { return false }
        if row != index { index = row; needsDisplay = true }
        return true
    }
}

/// A rounded, shadowed surface that floats over the panes.
final class CardView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        shadow = NSShadow()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = Theme.raised.cgColor
        layer?.borderColor = Theme.hairline.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.22
        layer?.shadowRadius = 24
        layer?.shadowOffset = CGSize(width: 0, height: 10)
    }

    // Clicks on the card's own surface stay here instead of reaching the text below it.
    override func mouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
