import AppKit
import OffshootStyle

/// Panes side by side, or above each other in a column. Columns share the width equally until an edge between them is dragged, and the row scrolls once they would get too narrow.
/// Changes are immediate: nothing slides or fades while the user is trying to write.
final class PaneStrip: NSView {
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private(set) var panes: [PaneView] = []
    private weak var focused: PaneView?
    /// Whether the page of the pane in use was gone to, and not its note. It stays so while a search or a list has the keyboard.
    private var isOnPage = false
    let focusBar = FocusBar()
    /// The lines between panes above each other.
    private var rules: [HairlineView] = []
    /// The width chosen for every overflow. A small window may show less of it.
    var overflowWidth = Theme.overflowWidth {
        didSet {
            overflowWidth = min(max(round(overflowWidth), Theme.overflowWidths.lowerBound), Theme.overflowWidths.upperBound)
        }
    }
    /// Called when an edge was dragged.
    var onResize: (() -> Void)?
    /// The edges between panes. They stay the same views while one is dragged.
    private var edges: [SideEdge] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = content
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        place()
    }

    enum Place { case first, before(PaneView), column(after: PaneView?), below(PaneView), overflow(of: PaneView), points(of: PaneView), left(of: PaneView) }

    func insert(_ pane: PaneView, at place: Place) {
        func index(_ other: PaneView) -> Int { panes.firstIndex(of: other) ?? panes.count }
        /// Where the panes that belong with this one end: its overflow, and with `column` everything stacked below it.
        func end(_ other: PaneView, column: Bool) -> Int {
            var next = index(other) + 1
            while next < panes.count, panes[next].host != nil || column && panes[next].isStacked { next += 1 }
            return min(next, panes.count)
        }
        evenOut()
        switch place {
        case .first: panes.insert(pane, at: 0)
        case .before(let other): panes.insert(pane, at: columns.first { $0.contains(other) }.map { index($0[0]) } ?? 0)
        case .column(let previous): panes.insert(pane, at: previous.map { end($0, column: true) } ?? panes.count)
        case .overflow(let host), .points(let host):
            panes.insert(pane, at: min(index(host) + 1, panes.count))
        case .below(let other):
            pane.isStacked = true
            pane.shares.column = other.shares.column
            panes.insert(pane, at: end(other, column: false))
        case .left(let other):
            pane.isStacked = true
            pane.shares.column = other.shares.column
            (pane.lead, pane.spot) = (other, .left)
            panes.insert(pane, at: end(other, column: false))
        }
        content.addSubview(pane)
        dropEdges()
        self.place()
    }

    /// Each column holds one note, or several above each other. Overflows are left out: they go with their notes.
    var columns: [[PaneView]] {
        panes.filter { $0.host == nil }.reduce(into: []) { columns, pane in
            if pane.isStacked, !columns.isEmpty { columns[columns.count - 1].append(pane) } else { columns.append([pane]) }
        }
    }

    typealias Side = (lead: PaneView, spot: PaneView.Spot)

    private func areInOneColumn(_ one: PaneView, _ other: PaneView) -> Bool { columns.contains { $0.contains(one) && $0.contains(other) } }

    /// The pane to the left of another in its row.
    private func left(of pane: PaneView) -> PaneView? { panes.first { $0.lead === pane && $0.spot == .left && areInOneColumn($0, pane) } }

    /// Whether a pane has a left and a right side, which other panes can be under.
    private func hasSides(_ pane: PaneView) -> Bool { left(of: pane) != nil || pane.web?.isHidden == false && pane.noteState != .hidden }

    /// Whether a pane takes only part of its column's width.
    private func isNested(_ pane: PaneView) -> Bool {
        guard let lead = pane.lead, areInOneColumn(lead, pane) else { return false }
        return pane.spot == .left ? left(of: lead) === pane : hasSides(lead)
    }

    private func panes(at spot: PaneView.Spot, of lead: PaneView) -> [PaneView] { panes.filter { $0.lead === lead && $0.spot == spot && isNested($0) } }

    /// Whether a column has other rows than this pane's own. Its page then cannot become a column without taking their height too.
    func sharesColumn(_ pane: PaneView) -> Bool {
        columns.first { $0.contains(pane) }?.contains { $0 !== pane && !($0.lead === pane && isNested($0)) } ?? false
    }

    /// What a new pane below this one, or below its page, goes under. Nil when it takes the whole width of the column.
    func side(of pane: PaneView, page: Bool) -> Side? {
        let own: Side? = hasSides(pane) ? (pane, page && left(of: pane) == nil ? .belowPage : .belowNote) : nil
        guard let lead = pane.lead, isNested(pane) else { return own }
        return pane.spot == .left ? own ?? (lead, .belowPage) : (lead, pane.spot)
    }

    func put(_ pane: PaneView, under side: Side?) {
        (pane.lead, pane.spot) = (side?.lead, side?.spot ?? .belowNote)
        dropEdges()
        place()
    }

    /// Whether another pane still fits below this one, or below its page.
    func canSplit(_ pane: PaneView, page: Bool) -> Bool {
        if let side = side(of: pane, page: page) {
            func height(_ pane: PaneView) -> CGFloat { pane.isHidden ? pane.web?.frame.height ?? 0 : pane.frame.height }
            let others = panes(at: side.spot, of: side.lead)
            let first = side.spot == .belowNote ? height(side.lead) : left(of: side.lead).map(height) ?? side.lead.web?.frame.height ?? 0
            let height = others.reduce(first) { $0 + height($1) }
            return height / CGFloat(others.count + 2) >= Theme.paneMinHeight
        }
        let stacked = columns.first { $0.contains(pane) }?.filter { !isNested($0) }.count ?? 1
        return bounds.height / CGFloat(stacked + 1) >= Theme.paneMinHeight
    }

    /// Shows a web page to the left of a note, or takes it away.
    func setWeb(_ web: WebPane?, for pane: PaneView) {
        pane.web?.publishBar?.preview.remove()
        pane.web?.removeFromSuperview()
        pane.web = web
        if let web { content.addSubview(web) }
        dropEdges()
        place()
    }

    /// Shows a panel to the right of a note, or takes it away.
    func setSide(_ side: SidePanel?, for pane: PaneView) {
        guard pane.side !== side else { return }
        pane.side?.removeFromSuperview()
        pane.side = side
        if let side { content.addSubview(side) }
        dropEdges()
        place()
    }

    /// Gives a note's web page a pane of its own, at the same place and width.
    func detachPage(of host: PaneView, to pane: PaneView) {
        let under = panes(at: .belowPage, of: host)
        (pane.web, host.web) = (host.web, nil)
        pane.noteState = .hidden
        if pane.spot == .left, pane.lead === host { // it stays in the row, and what was to the left of the page still is
            pane.shares.row = host.shares.web
            for other in panes where other !== pane && other.lead === host && other.spot == .left { other.lead = pane }
            dropEdges()
            return place()
        }
        pane.shares.column = host.shares.column * host.shares.web
        host.shares.column *= 2 - host.shares.web
        carry(under, after: pane)
        dropEdges()
        place()
    }

    /// Moves panes, with what is shown beside them, to follow another in its column.
    private func carry(_ moved: [PaneView], after pane: PaneView) {
        let all = panes.filter { other in moved.contains { $0 === other || $0 === other.host } }
        guard !all.isEmpty else { return }
        panes.removeAll { all.contains($0) }
        panes.insert(contentsOf: all, at: (panes.lastIndex { $0 === pane || $0.host === pane } ?? panes.count - 1) + 1)
    }

    /// Undoes `detachPage`. The pane stays, without a page.
    func attachPage(of pane: PaneView, to host: PaneView) {
        let under = (columns.first { $0.contains(pane) } ?? []).filter { $0 !== pane }
        (host.web, pane.web) = (pane.web, nil)
        if pane.spot == .left, pane.lead === host {
            host.shares.web = pane.shares.row
            pane.lead = nil
            for other in panes where other.lead === pane && other.spot == .left { other.lead = host }
            dropEdges()
            return place()
        }
        carry(under, after: host)
        for other in under { (other.lead, other.spot) = (host, .belowPage) }
        host.shares.column /= 2 - host.shares.web
        dropEdges()
        place()
    }

    func setNote(_ state: PaneView.NoteState, for pane: PaneView) {
        guard pane.noteState != state else { return }
        pane.noteState = state
        place()
    }

    func remove(_ pane: PaneView) {
        if let left = left(of: pane) { // it takes the place of the one closed
            (left.lead, left.spot, left.shares.row) = (pane.lead, pane.spot, pane.shares.row)
            carry([left], after: pane)
        }
        // The pane below the first of a column takes its place.
        if let index = panes.firstIndex(of: pane), pane.host == nil, !pane.isStacked,
           let next = panes[(index + 1)...].first(where: { $0.host == nil }) { next.isStacked = false }
        panes.removeAll { $0 === pane }
        pane.side?.removeFromSuperview()
        pane.web?.publishBar?.preview.remove()
        pane.web?.removeFromSuperview()
        pane.removeFromSuperview()
        place()
    }

    // MARK: Sizes

    /// The shares of each note's pane, for the next start.
    var shares: [PaneView.Shares] {
        get { panes.filter { $0.host == nil }.map(\.shares) }
        set {
            for (pane, shares) in zip(panes.filter { $0.host == nil }, newValue) { pane.shares = shares }
            place()
        }
    }

    /// Makes the average share 1, so that a new pane, whose share is 1, gets as much room as the others have on average.
    private func evenOut() {
        let columns = columns, average = columns.reduce(0) { $0 + $1[0].shares.column } / CGFloat(max(columns.count, 1))
        for column in columns {
            let whole = column.filter { !isNested($0) }, height = whole.reduce(0) { $0 + $1.shares.row } / CGFloat(max(whole.count, 1))
            for pane in column { pane.shares.column /= average }
            for pane in whole { pane.shares.row /= height }
        }
    }

    /// Divides a length by shares. No part gets less than its least, unless there is too little for all.
    static func divide(_ length: CGFloat, by shares: [CGFloat], least: [CGFloat]) -> [CGFloat] {
        guard length > least.reduce(0, +) else { return divide(length, by: least, least: least.map { _ in 0 }, whole: false) }
        return divide(length, by: shares, least: least, whole: true)
    }

    private static func divide(_ length: CGFloat, by shares: [CGFloat], least: [CGFloat], whole: Bool) -> [CGFloat] {
        var fixed: Set<Int> = [], parts = shares
        while true {
            let free = shares.indices.filter { !fixed.contains($0) }
            let rest = length - fixed.reduce(0) { $0 + least[$1] }, sum = free.reduce(0) { $0 + shares[$1] }
            for index in shares.indices { parts[index] = fixed.contains(index) ? least[index] : rest * shares[index] / max(sum, 0.0001) }
            let small = free.filter { parts[$0] < least[$0] - 0.01 }
            if small.isEmpty || !whole { break }
            fixed.formUnion(small)
        }
        // Whole points, and nothing left over.
        var end: CGFloat = 0, edge: CGFloat = 0
        return parts.indices.map { index in
            end += parts[index]
            let next = index == parts.count - 1 ? length : round(end)
            defer { edge = next }
            return next - edge
        }
    }

    /// Gives two neighbours new sizes with the same sum.
    private static func moved(_ sizes: [CGFloat], at index: Int, by distance: CGFloat, least: [CGFloat]) -> [CGFloat] {
        var sizes = sizes
        let both = sizes[index] + sizes[index + 1]
        let first = max(min(sizes[index] + distance, both - least[index + 1]), min(least[index], both / 2))
        (sizes[index], sizes[index + 1]) = (first, both - first)
        return sizes
    }

    private func dropEdges() {
        edges.forEach { $0.removeFromSuperview() }
        edges = []
    }

    func focus(_ pane: PaneView) {
        focused = pane
        isOnPage = pane.web?.hasFocus == true
        for other in panes { other.setFocused(other === pane && !isOnPage); other.web?.setFocused(other.web?.hasFocus == true) }
        placeFocusBar()
        reveal()
    }

    /// Puts the bar at the top of the note or page in use. One alone needs none.
    private func placeFocusBar() {
        let shown = panes.flatMap { [$0.web, $0, $0.side] as [NSView?] }.compactMap { $0 }.filter { !$0.isHidden }
        let used = focused.flatMap { pane in pane.side?.hasFocus == true ? pane.side : shown.first { $0 === (isOnPage || pane.isHidden ? pane.web : pane) } ?? shown.first { $0 === pane } }
        focusBar.isHidden = used == nil || shown.count < 2
        guard let used, !focusBar.isHidden else { return }
        if content.subviews.last !== focusBar { content.addSubview(focusBar) }
        focusBar.frame = NSRect(x: used.frame.minX, y: used.frame.minY, width: used.frame.width, height: FocusBar.height)
        focusBar.needsDisplay = true
    }

    private func place() {
        guard bounds.width > 0, !panes.isEmpty else { return }
        for pane in panes {
            // A web page takes the place of the points while it is open.
            pane.isHidden = (pane.host ?? pane).noteState == .hidden || pane.part == .points && (pane.host?.web != nil || pane.host?.side != nil)
            // A note has either the page or the panel beside it, so that both sides stay wide enough to read.
            pane.side?.isHidden = pane.noteState == .hidden
            pane.web?.isHidden = pane.isReplacingPage && pane.noteState == .peeking || pane.side?.isHidden == false
        }
        /// A note with what is shown beside it.
        func row(_ pane: PaneView) -> [NSView] {
            ([pane.web] + panes.filter { $0.host === pane && $0.part == .points } + [pane, pane.side] + panes.filter { $0.host === pane && $0.part == .overflow }).compactMap { $0 }.filter { !$0.isHidden }
        }
        func isOverflow(_ view: NSView) -> Bool { (view as? PaneView)?.part == .overflow }
        /// How many notes and pages are next to each other at a pane, with those under its page and its note.
        func wideness(_ pane: PaneView) -> Int {
            let own = row(pane).filter { !isOverflow($0) }.count, page = panes(at: .belowPage, of: pane), note = panes(at: .belowNote, of: pane), left = self.left(of: pane)
            if left == nil, page.isEmpty, note.isEmpty { return own }
            return max(left.map(wideness) ?? 1, page.map(wideness).max() ?? 1) + max(left == nil ? own - 1 : own, note.map(wideness).max() ?? 1)
        }
        func hasOverflow(_ pane: PaneView) -> Bool { row(pane).contains(where: isOverflow) || self.left(of: pane).map(hasOverflow) == true || panes(at: .belowPage, of: pane).contains(where: hasOverflow) || panes(at: .belowNote, of: pane).contains(where: hasOverflow) }
        let all = columns, groups = all.map { $0.filter { !isNested($0) } }
        let side = min(max(Theme.overflowWidths.lowerBound, min(overflowWidth, bounds.width - Theme.paneMinWidth)), bounds.width)
        // The row that needs the most room sets what its column needs. Notes and pages share what the overflows leave.
        let wide = groups.map { CGFloat($0.map(wideness).max() ?? 1) }
        let sides = groups.map { $0.contains(where: hasOverflow) ? side : 0 }
        let need = wide.reduce(0, +) * min(Theme.paneMinWidth, bounds.width) + CGFloat(sides.filter { $0 > 0 }.count) * Theme.overflowWidths.lowerBound
        content.setFrameSize(NSSize(width: max(bounds.width, need), height: bounds.height))
        let least = wide.map { $0 * Theme.paneLeast.width }
        let widths = Self.divide(content.frame.width - sides.reduce(0, +), by: zip(groups, wide).map { $0[0].shares.column * $1 }, least: least)

        rules.forEach { $0.removeFromSuperview() }
        rules = []
        var used = 0
        /// An edge at a place, which moves something when dragged.
        func edge(_ frame: NSRect, isLevel: Bool = false, reset: @escaping () -> Void, start: @escaping () -> (CGFloat) -> Void) {
            if used == edges.count { edges.append(SideEdge()); content.addSubview(edges[used]) }
            let edge = edges[used]
            used += 1
            edge.isLevel = isLevel
            edge.frame = frame
            edge.onStart = start
            edge.onReset = { [weak self] in reset(); self?.place() }
            edge.onEnd = { [weak self] in self?.onResize?() }
        }
        /// Keeps the widths of columns as their shares.
        func keep(_ widths: [CGFloat]) { for (index, group) in all.enumerated() { for pane in group { pane.shares.column = widths[index] / wide[index] } } }

        /// A line above a pane, and the edge there that changes the heights of both.
        func division(at frame: NSRect, reset: @escaping () -> Void, start: @escaping () -> (CGFloat) -> Void) {
            let rule = HairlineView(frame: NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 1))
            content.addSubview(rule, positioned: .below, relativeTo: edges.first)
            rules.append(rule)
            edge(NSRect(x: frame.minX, y: frame.minY - 4, width: frame.width, height: 8), isLevel: true, reset: reset, start: start)
        }
        /// The edge between a note and the page or note to its left. `set` keeps the share of the left one.
        func pageEdge(_ parts: [CGFloat], in frame: NSRect, set: @escaping (CGFloat) -> Void) {
            edge(NSRect(x: frame.minX + parts[0] - 4, y: frame.minY, width: 8, height: frame.height), reset: { set(1) }) { [weak self] in { distance in
                let new = Self.moved(parts, at: 0, by: distance, least: [Theme.paneLeast.width, Theme.paneLeast.width])
                set(2 * new[0] / (parts[0] + parts[1]))
                self?.place()
            } }
        }
        func pageParts(_ share: CGFloat, _ width: CGFloat) -> [CGFloat] { Self.divide(width, by: [share, 2 - share], least: [Theme.paneLeast.width, Theme.paneLeast.width]) }
        /// Puts what a pane shows next to each other.
        func line(_ views: [NSView], of pane: PaneView, in frame: NSRect) {
            let hasSide = views.contains { $0 is SidePanel }, hasOverflow = views.contains(where: isOverflow), own = min(side, max(frame.width - Theme.paneLeast.width, frame.width / 2)), flexible = frame.width - (hasOverflow ? own : 0)
            let parts = views.filter { !isOverflow($0) }.count == 2 ? pageParts(hasSide ? pane.sideShare : pane.shares.web, flexible) : [flexible]
            var x = frame.minX
            for (place, view) in views.enumerated() {
                view.frame = NSRect(x: x, y: frame.minY, width: isOverflow(view) ? own : parts[place], height: frame.height)
                x = view.frame.maxX
                (view as? PaneView)?.showsDivider = view.frame.minX > 0
                (view as? WebPane)?.showsDivider = view.frame.minX > 0
                (view as? SidePanel)?.showsDivider = true
                view.needsLayout = true
                view.layoutSubtreeIfNeeded()
            }
            if parts.count == 2 { pageEdge(parts, in: frame) { if hasSide { pane.sideShare = $0 } else { pane.shares.web = $0 } } }
            if hasOverflow {
                // Only this column's note and its overflow change. Overflows in other columns get the same width.
                let room = zip(zip(widths, sides), least).filter { $0.0.1 > 0 }.map { $0.0.0 + $0.0.1 - $0.1 }.min() ?? side
                let set: (CGFloat) -> Void = { [weak self] width in
                    guard let self else { return }
                    self.overflowWidth = min(width, room)
                    let new = min(self.overflowWidth, max(Theme.overflowWidths.lowerBound, self.bounds.width - Theme.paneMinWidth))
                    keep(zip(widths, sides).map { $1 > 0 ? $0 + $1 - new : $0 })
                }
                edge(NSRect(x: frame.maxX - own - 4, y: frame.minY, width: 8, height: frame.height), reset: { set(Theme.overflowWidth) }) { [weak self] in { set(own - $0); self?.place() } }
            }
        }
        /// Puts a page or a note above the panes under it.
        func pile(_ first: (NSRect) -> Void, above under: [PaneView], in frame: NSRect) {
            let short = Array(repeating: Theme.paneLeast.height, count: under.count + 1)
            let heights = Self.divide(frame.height, by: [1] + under.map(\.shares.row), least: short)
            func keep(_ heights: [CGFloat]) { for (other, height) in zip(under, heights.dropFirst()) { other.shares.row = height / heights[0] } }
            var top = frame.minY
            for (number, height) in heights.enumerated() {
                let part = NSRect(x: frame.minX, y: top, width: frame.width, height: height)
                if number == 0 { first(part) } else {
                    fill(under[number - 1], in: part)
                    division(at: part, reset: {
                        var even = heights
                        (even[number - 1], even[number]) = ((heights[number - 1] + heights[number]) / 2, (heights[number - 1] + heights[number]) / 2)
                        keep(even)
                    }) { [weak self] in { keep(Self.moved(heights, at: number - 1, by: $0, least: short)); self?.place() } }
                }
                top += height
            }
        }
        /// Shows a pane, with the one to its left and the panes under both sides.
        func fill(_ pane: PaneView, in frame: NSRect) {
            let views = row(pane), page = panes(at: .belowPage, of: pane), note = panes(at: .belowNote, of: pane), first = self.left(of: pane)
            guard first != nil || !page.isEmpty || !note.isEmpty else { return line(views, of: pane, in: frame) }
            let beside = first == nil ? views.filter { $0 !== pane.web } : views
            let noteHas = beside.contains(where: isOverflow) || note.contains(where: hasOverflow), pageHas = first.map(hasOverflow) == true || page.contains(where: hasOverflow)
            let parts = pageParts(first?.shares.row ?? pane.shares.web, frame.width - (noteHas || pageHas ? side : 0)), left = parts[0] + (pageHas && !noteHas ? side : 0)
            pile({ if let first { fill(first, in: $0) } else { line([pane.web].compactMap { $0 }, of: pane, in: $0) } }, above: page, in: NSRect(x: frame.minX, y: frame.minY, width: left, height: frame.height))
            pile({ line(beside, of: pane, in: $0) }, above: note, in: NSRect(x: frame.minX + left, y: frame.minY, width: frame.width - left, height: frame.height))
            pageEdge(parts, in: NSRect(x: frame.minX + left - parts[0], y: frame.minY, width: frame.width, height: frame.height)) { if let first { first.shares.row = $0 } else { pane.shares.web = $0 } }
        }

        var left: CGFloat = 0
        for (index, group) in groups.enumerated() {
            let right = left + widths[index] + sides[index]
            let short = group.map { _ in Theme.paneLeast.height }
            let heights = Self.divide(bounds.height, by: group.map(\.shares.row), least: short)
            var top: CGFloat = 0
            for (number, pane) in group.enumerated() {
                let frame = NSRect(x: left, y: top, width: right - left, height: heights[number])
                fill(pane, in: frame)
                if number > 0 {
                    division(at: frame, reset: {
                        let mean = (heights[number - 1] + heights[number]) / 2
                        for (other, pane) in group.enumerated() { pane.shares.row = other == number - 1 || other == number ? mean : heights[other] }
                    }) { [weak self] in { distance in
                        for (pane, height) in zip(group, Self.moved(heights, at: number - 1, by: distance, least: short)) { pane.shares.row = height }
                        self?.place()
                    } }
                }
                top += heights[number]
            }
            if index > 0 {
                edge(NSRect(x: left - 4, y: 0, width: 8, height: bounds.height), reset: {
                    var even = widths
                    let mean = (widths[index - 1] + widths[index]) / (wide[index - 1] + wide[index])
                    (even[index - 1], even[index]) = (mean * wide[index - 1], mean * wide[index])
                    keep(even)
                }) { [weak self] in { keep(Self.moved(widths, at: index - 1, by: $0, least: least)); self?.place() } }
            }
            left = right
        }
        while edges.count > used { edges.removeLast().removeFromSuperview() }
        placeFocusBar()
        if !edges.contains(where: \.isDragging) { reveal() }
    }

    private func reveal() {
        guard let focused else { return }
        var offset = scroll.contentView.bounds.minX
        var place = focused.isHidden ? focused.web?.frame ?? focused.frame : focused.frame
        if let other = focused.host ?? panes.first(where: { $0.host === focused }), !other.isHidden {
            // The note and its overflow together when both fit.
            let both = place.union(other.frame)
            if both.width <= bounds.width { place = both }
        }
        if let web = focused.web, !focused.isHidden, !web.isHidden {
            // The page and its note together when both fit.
            let both = place.union(web.frame)
            place = both.width <= bounds.width ? both : web.hasFocus ? web.frame : place
        }
        offset = min(max(offset, place.maxX - bounds.width), place.minX)
        scroll.contentView.scroll(to: NSPoint(x: max(0, min(offset, content.frame.width - bounds.width)), y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
