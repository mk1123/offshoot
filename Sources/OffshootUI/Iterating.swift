import AppKit
import OffshootStyle
import OffshootCore

/// A paragraph being written from points, which are shown faintly above it.
struct Drafting {
    let pane: PaneView, numbers: [Int]
    /// Where the paragraph starts. Only typing in it is possible while this lasts, so it stays there.
    let place: Int
}

extension Workspace {
    func points(of pane: PaneView) -> PaneView? { strip.panes.first { $0.host === pane && $0.part == .points } }

    /// Revises the note in use where it is. With several notes selected, starts an essay from them. In an essay that has points, shows or hides them.
    @objc public func iterate(_ sender: Any?) {
        prepareToPublish()
        let pane: PaneView = focused.host ?? focused
        let picked = list.selectedFiles.count > 1 ? list.selectedFiles : [pane.file]
        if picked.count == 1, store.hasPoints(pane.file) { return togglePoints(of: pane) }
        if picked.count == 1 { return revise(pane) }
        let files = picked.filter { store.note($0)?.isEmptyDraft == false }
        guard !files.isEmpty, let note = attempt({ try store.startDraft(from: files) }) ?? nil else { return Beep.play() }
        showDraft(note.file)
        toast.show("Your notes are unchanged. This is a new essay.")
    }

    private func togglePoints(of pane: PaneView) {
        if let open = points(of: pane) {
            hiddenPoints.insert(pane.file)
            if focused === open { focus(pane) }
            strip.remove(open)
        } else {
            hiddenPoints.remove(pane.file)
            syncPoints(of: pane)
        }
        remember()
    }

    /// Shows the points beside a note that has them, and takes them away from one that has none.
    func syncPoints(of pane: PaneView) {
        guard pane.part == .body else { return }
        let isWanted = store.hasPoints(pane.file) && !pane.isBrowsing && !hiddenPoints.contains(pane.file)
        guard let open = points(of: pane) else { if isWanted { _ = addPane(pane.file, at: .points(of: pane), beside: pane, part: .points) }; return }
        if !isWanted { if focused === open { focus(pane) }; return strip.remove(open) }
        if open.file != pane.file { keepPlace(of: open); open.file = pane.file; load(open) }
    }

    /// Crosses out what the draft was written from.
    func updateUsed(in pane: PaneView) {
        guard pane.part == .points, let used = store.note(pane.file)?.page.body.numbers, pane.text.style.used != used else { return }
        pane.text.style.used = used
        pane.text.restyle()
    }

    // MARK: Writing from points

    /// Starts a paragraph below the one the draft's caret is in, with the chosen points above it.
    func writeFromPoints() {
        let points: PaneView = focused
        guard let pane = points.host else { return }
        commit(points)
        commit(pane)
        endDrafting()
        let range = points.text.selectedRange(), words = store.points(at: range, in: points.file)
        guard !words.isEmpty, let numbers = attempt({ try store.number(range, in: points.file) }), let spot = store.newParagraph(near: pane.text.selectedRange().location, in: pane.file) else { return Beep.play() }
        syncPanes(showing: pane.file)
        points.text.setSelectedRange(NSRange(location: range.location, length: 0)) // the points light up instead
        focus(pane)
        if spot.needsRoom { pane.text.replace(NSRange(location: spot.place, length: 0), with: "\n\n") }
        let place = spot.place + (spot.needsRoom ? 2 : 0)
        pane.text.setSelectedRange(NSRange(location: place, length: 0))
        drafting = Drafting(pane: pane, numbers: numbers, place: place)
        pane.text.style.prompt = MarkdownStyle.Prompt(words, above: place, size: textSize)
        pane.text.restyle()
        pane.text.scrollRangeToVisible(NSRange(location: place, length: 0))
        updateLit(from: pane)
    }

    /// Once something is written, the paragraph belongs to its points.
    func tieDrafting(in pane: PaneView) {
        guard let drafting, drafting.pane === pane, let new = attempt({ try store.tie(drafting.numbers, at: drafting.place, in: pane.file) }) else { return }
        if new != pane.file { moved(pane.file, to: new) } else { syncPanes(showing: new) }
    }

    func endDrafting() {
        guard let drafting else { return }
        self.drafting = nil
        drafting.pane.text.style.prompt = nil
        drafting.pane.text.restyle()
    }

    /// Moving the caret out of the paragraph ends it. The caret also moves in the middle of an edit, so this looks once that is over.
    func endDraftingElsewhere() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let drafting = self.drafting, !drafting.pane.text.hasMarkedText(), drafting.pane.text.style.edits.isEmpty else { return }
            let text = drafting.pane.text.string as NSString, caret = drafting.pane.text.selectedRange().location
            if drafting.place > text.length || text.lineRange(for: NSRange(location: min(caret, text.length), length: 0)).location != drafting.place { self.endDrafting() }
        }
    }

    /// Lights up the points of the paragraph at the caret, or the paragraphs written from the point there.
    func updateLit(from pane: PaneView) {
        guard pane.part != .overflow, pane.text.style.edits.isEmpty, let page = store.note(pane.file)?.page else { return }
        let note = pane.host ?? pane
        guard let points = points(of: note) else { return }
        let other = pane === note ? points : note, own: Part = pane.part, others: Part = other.part
        let caret = pane.text.selectedRange()
        let numbers = drafting?.pane === pane ? Set(drafting!.numbers) : page[own].numbers(at: caret)
        let lit = numbers.isEmpty ? [] : page[others].ranges(of: numbers)
        pane.text.lit = []
        guard other.text.lit != lit else { return }
        other.text.lit = lit
        if let first = lit.first { other.text.scrollRangeToVisible(first) }
    }

    // MARK: Crossing out, versions and moving

    func crossOutPoints() {
        let pane: PaneView = focused
        commit(pane)
        guard let new = attempt({ try store.crossOut(pane.text.selectedRange(), in: pane.file) }) else { return }
        changed(pane.file, to: new)
    }

    /// Puts the draft on the left, to write it again.
    @objc public func startNextDraft(_ sender: Any?) {
        prepareToPublish()
        endDrafting()
        let pane: PaneView = focused.host ?? focused
        guard store.hasPoints(pane.file), let new = attempt({ try store.startNextDraft(pane.file) }) ?? nil else { return Beep.play() }
        hiddenPoints.remove(pane.file)
        changed(pane.file, to: new)
        syncPoints(of: pane)
        focus(pane)
        pane.text.setSelectedRange(NSRange(location: Markdown.bodyStart(of: pane.text.string), length: 0))
        if let points = points(of: pane) { points.scrollOffset = 0 }
        toast.show("Your last version is on the left")
    }

    @objc public func showEarlierDraft(_ sender: Any?) { showRound(by: -1) }
    @objc public func showLaterDraft(_ sender: Any?) { showRound(by: 1) }

    private func showRound(by offset: Int) {
        let pane: PaneView = focused.host ?? focused
        guard let page = store.note(pane.file)?.page, page.rounds.indices.contains(page.showing + offset) else { return Beep.play() }
        showRound(page.showing + offset, of: pane)
    }

    private func showRound(_ index: Int, of pane: PaneView) {
        endDrafting()
        commit(pane)
        if let points = points(of: pane) { commit(points) }
        guard let new = attempt({ try store.showRound(index, of: pane.file) }) else { return }
        changed(pane.file, to: new)
    }

    /// Every version that can be on the left.
    func chooseRound(of points: PaneView) {
        guard let pane = points.host, let page = store.note(pane.file)?.page else { return }
        let menu = NSMenu()
        for index in page.rounds.indices {
            let item = ActionItem(Self.name(ofRound: index)) { [weak self, weak pane] in if let self, let pane { self.showRound(index, of: pane) } }
            item.state = index == page.showing ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: points.bounds.width - 160, y: 36), in: points)
    }

    static func name(ofRound index: Int) -> String { index == 0 ? "Points" : "Version \(index)" }

    @objc public func moveLinesUp(_ sender: Any?) { moveLines(up: true) }
    @objc public func moveLinesDown(_ sender: Any?) { moveLines(up: false) }

    private func moveLines(up: Bool) {
        finishVersions()
        guard !bar.isActive, window.firstResponder === focused.text else { return Beep.play() }
        endDrafting()
        let pane: PaneView = focused
        commit(pane)
        let caret = pane.text.selectedRange()
        // The caret stays on the same words of the lines that move.
        let old = store.movingLines(at: caret.location, part: pane.part, in: pane.file)
        guard let done = attempt({ try store.moveLines(caret, up: up, part: pane.part, in: pane.file) }) ?? nil else { return Beep.play() }
        finishMove(done, in: pane, caret: caret.length > 0 ? nil : old.map { caret.location - $0.location })
    }

    private func finishMove(_ done: (file: String, range: NSRange), in pane: PaneView, caret: Int?) {
        changed(pane.file, to: done.file)
        pane.text.setSelectedRange(caret.map { NSRange(location: done.range.location + min(max(0, $0), done.range.length), length: 0) } ?? done.range)
        pane.text.scrollRangeToVisible(done.range)
    }

    func textView(_ view: NoteTextView, linesMovingAt place: Int) -> NSRange? {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return nil }
        commit(pane)
        return store.movingLines(at: place, part: pane.part, in: pane.file)
    }

    func textView(_ view: NoteTextView, moveLinesAt place: Int, near target: Int) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        endDrafting()
        if let done = attempt({ try store.moveLines(at: NSRange(location: place, length: 0), near: target, part: pane.part, in: pane.file) }) ?? nil { finishMove(done, in: pane, caret: 0) }
    }
}
