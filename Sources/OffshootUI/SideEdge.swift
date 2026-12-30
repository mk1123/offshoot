import AppKit

/// The edge between two parts of the window, which can be dragged. A double click brings back the usual sizes.
final class SideEdge: NSView {
    /// Called when a drag starts. What it returns gets how far the mouse has gone since then: to the right, or down.
    var onStart: (() -> (CGFloat) -> Void)?
    var onReset: (() -> Void)?
    var onEnd: (() -> Void)?
    /// Whether the parts are above each other.
    var isLevel = false { didSet { if isLevel != oldValue { window?.invalidateCursorRects(for: self) } } }
    private var drag: (from: NSPoint, move: (CGFloat) -> Void)?
    var isDragging: Bool { drag != nil }

    var cursor: NSCursor { isLevel ? .resizeUpDown : .resizeLeftRight }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { cursor.set() }
    override func cursorUpdate(with event: NSEvent) { cursor.set() }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onReset?() }
        drag = onStart.map { (event.locationInWindow, $0()) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let to = event.locationInWindow
        drag.move(isLevel ? drag.from.y - to.y : to.x - drag.from.x)
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        onEnd?()
    }
}
