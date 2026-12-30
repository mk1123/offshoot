import AppKit
import OffshootCore
import OffshootStyle

// Writing about passages of a page, and bringing thoughts from linked notes together under new sentences.

extension Workspace {
    // MARK: Writing about a page

    /// Starts a thought about words selected in the page beside a note. It goes in the note that is open there, else in the note about the page.
    func write(_ typed: String, about quote: Quote, in pane: PaneView) {
        if pane.noteState != .shown { showCompanion(in: pane) }
        put(typed, behind: [.quote(quote)], near: nil, in: pane)
        updateMarks(of: pane)
    }

    /// Puts the passage selected in the page behind the line at the note's caret. Without a line there, it waits with the note.
    @objc public func quoteFromPage(_ sender: Any?) {
        let pane: PaneView = focused
        guard let web = pane.web, web.publishBar == nil else { return Beep.play() }
        web.selection { [weak self, weak pane, weak web] text in
            guard let self, let pane, let web, let text, pane.web === web else { return Beep.play() }
            let isOpen = pane.noteState == .shown
            if !isOpen { self.showCompanion(in: pane) }
            self.commit(pane)
            let quote = web.quote(text), caret = pane.text.selectedRange().location, old = pane.file
            let line = isOpen ? self.store.thoughts(in: old).first { NSLocationInRange(caret, $0.range) || caret == NSMaxRange($0.range) } : nil
            guard let new = self.attempt({ try line.map { try self.store.add([.quote(quote)], toLineAt: $0.range.location, in: old) } ?? self.store.keep(quote, in: old) }) else { return }
            self.changed(old, to: new)
            self.toast.show(line == nil ? "Kept with the note, without a thought" : "Attached to “\(line!.text.prefix(40))\(line!.text.count > 40 ? "…" : "")”")
            self.updateMarks(of: pane)
        }
    }

    /// Puts the caret on an empty line at the end of the writing.
    func startLine(in pane: PaneView) {
        commit(pane)
        let end = store.lineAtEnd(of: pane.file)
        if end.needsRoom { pane.text.replace(NSRange(location: end.place, length: 0), with: "\n\n") }
        let place = end.place + (end.needsRoom ? 2 : 0), ns = pane.text.string as NSString
        if place < ns.length, ns.character(at: place) != 10 { pane.text.replace(NSRange(location: place, length: 0), with: "\n\n") }
        pane.text.setSelectedRange(NSRange(location: place, length: 0))
        pane.text.scrollRangeToVisible(pane.text.selectedRange())
    }

    private func put(_ typed: String, behind: [Support], near caret: Int?, in pane: PaneView, dropping: [Quote] = []) {
        finishVersions()
        endDrafting()
        commit(pane)
        let old = pane.file, session = nextSession()
        guard let done = attempt({ () -> (file: String, range: NSRange) in
            var file = old
            for quote in dropping { file = try store.dropLoose(quote, in: file, session: session) }
            return try store.write(typed, behind: behind, near: caret, in: file, session: session)
        }) else { return }
        store.end(session, on: done.file)
        changed(old, to: done.file)
        focus(pane)
        store.goOn(at: NSMaxRange(done.range), in: done.file)
        pane.text.setSelectedRange(NSRange(location: NSMaxRange(done.range), length: 0))
        pane.text.scrollRangeToVisible(pane.text.selectedRange())
    }

    // MARK: The panel

    /// Shows what he wrote in the notes linked with this one, or closes that.
    @objc public func toggleLinked(_ sender: Any?) {
        finishVersions(returning: versionsAreListed)
        let pane: PaneView = focused.host ?? focused
        if pane.side != nil, pane.side?.mode != .wording { return closeSide(of: pane) }
        showSide(.linked, of: pane)
        pane.side?.activate()
    }

    func closeSide(of pane: PaneView) {
        guard pane.side != nil else { return }
        focus(pane)
        strip.setSide(nil, for: pane)
        pane.text.chosen = []
        updateLabels(of: pane)
    }

    func showSide(_ mode: SidePanel.Mode, of pane: PaneView) {
        strip.panes.forEach(commit)
        if pane.side == nil {
            let side = SidePanel()
            side.onFind = { [weak self, weak pane] in if let self, let pane { self.refreshSide(of: pane) } }
            side.onType = { [weak self, weak pane] in if let self, let pane { self.writeAboutChosen($0, in: pane) } }
            side.onFocus = { [weak self, weak pane] in if let self, let pane { self.sideGotKeyboard(of: pane) } }
            side.onEscape = { [weak self, weak pane] in if let self, let pane { self.leaveSide(of: pane) } }
            side.onButton = { [weak self, weak pane] in
                guard let self, let pane, let side = pane.side else { return }
                if side.mode == .linked { side.showsOnlyUnused.toggle(); self.refreshSide(of: pane) } else { self.leaveSide(of: pane) }
            }
            side.onStep = { [weak self, weak pane] in if let self, let pane { self.stepWording($0, in: pane) } }
            side.before = mode
            strip.setSide(side, for: pane)
            updateLabels(of: pane)
        } else if let side = pane.side, side.mode == .linked { side.before = .linked }
        if mode == .linked { pane.side?.before = .linked }
        pane.side?.mode = mode
        pane.side?.wordingPicked = nil
        refreshSide(of: pane)
        updateLabels(of: pane)
    }

    private func sideGotKeyboard(of pane: PaneView) {
        if focused !== pane { focus(pane); pane.side?.activate() }
        strip.focus(pane)
    }

    /// One step back: from a page to where it was opened, then what was chosen, then the panel itself.
    private func leaveSide(of pane: PaneView) {
        guard let side = pane.side else { return }
        if side.mode != .linked, side.before != side.mode || side.mode == .page {
            side.mode = side.mode == .page ? side.before : .linked
            side.before = .linked
            refreshSide(of: pane)
            window.makeFirstResponder(side.sheet)
        } else if !side.chosen.isEmpty {
            side.chosen = []
            refreshSide(of: pane)
        } else { closeSide(of: pane) }
    }

    /// The pane shows another note now.
    func resetSide(of pane: PaneView) {
        guard let side = pane.side else { return }
        if side.mode == .wording { strip.setSide(nil, for: pane); return updateLabels(of: pane) }
        side.chosen = []
        (side.mode, side.before) = (.linked, .linked)
        refreshSide(of: pane)
    }

    /// Typing does not wait for the panel: it follows once he pauses.
    func refreshSidesSoon() {
        guard strip.panes.contains(where: { $0.side != nil }) else { return }
        sideTimer?.invalidate()
        sideTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in self?.refreshSides() }
    }

    func refreshSides() { for pane in strip.panes where pane.side != nil { refreshSide(of: pane) } }

    private func refreshSide(of pane: PaneView) {
        guard let side = pane.side else { return }
        // A line that says something else now is not the one he chose.
        side.chosen = side.chosen.compactMap { pick in
            guard case .line(let line) = pick else { return pick }
            return store.thoughts(in: line.file).first { $0.text == line.text }.map(SidePanel.Pick.line)
        }
        pane.text.chosen = side.chosen.compactMap { if case .line(let line) = $0, line.file == pane.file { line.range } else { nil } }
        switch side.mode {
        case .page: break
        case .wording:
            guard let old = otherWording(of: pane) else {
                if side.before == .linked { side.mode = .linked; return refreshSide(of: pane) }
                strip.setSide(nil, for: pane)
                return updateLabels(of: pane)
            }
            prepare(side.wording)
            side.show(wording: old.content, size: textSize, title: old.title, hasOthers: old.count > 2)
        case .linked:
            let (rows, count) = linkedRows(of: pane, side)
            side.show(rows, title: "What you wrote in \(count) linked note\(count == 1 ? "" : "s")", button: side.showsOnlyUnused ? "Show all" : "Only what I haven’t used")
        case .behind(let file, let id):
            guard let thought = store.line(of: .thought(note: store.note(file).map { store.linkTarget(for: $0) } ?? "", id: id)), thought.thought?.behind.isEmpty == false else { side.mode = .linked; side.before = .linked; return refreshSide(of: pane) }
            side.show(behindRows(of: thought, in: pane), title: "Behind this thought", button: side.before == .linked ? "Back  esc" : "Close  esc")
        case .loose(let file):
            let quotes = store.loose(in: file)
            guard !quotes.isEmpty else { side.mode = .linked; side.before = .linked; return refreshSide(of: pane) }
            let rows = quotes.flatMap { quote -> [SideRow] in quoteRows(quote, about: "", in: pane, isChoice: true) }
            side.show([SideRow(look: .hint, text: "Click one and type to write about it.")] + rows, title: "Passages without a thought", button: "Close  esc")
        }
    }

    private func choose(_ pick: SidePanel.Pick, in pane: PaneView) {
        guard let side = pane.side else { return }
        if let index = side.chosen.firstIndex(of: pick) { side.chosen.remove(at: index) } else { side.chosen.append(pick) }
        refreshSide(of: pane)
    }

    private func linkedRows(of pane: PaneView, _ side: SidePanel) -> ([SideRow], Int) {
        let notes = store.linked(with: pane.file), wanted = side.field.stringValue.trimmingCharacters(in: .whitespaces)
        // Which of this note's sentences a thought is under already.
        var used: [String: String] = [:]
        for sentence in store.thoughts(in: pane.file) {
            for support in sentence.thought?.behind ?? [] { if let line = store.line(of: support), let id = line.thought?.id { used[line.file + "#" + id] = sentence.text } }
        }
        var rows: [SideRow] = []
        for note in notes {
            let faded = note.page.body.spans.filter(\.isGhost).map(\.range) // what he no longer thinks
            let lines = store.thoughts(in: note.file).filter { line in !faded.contains { NSIntersectionRange($0, line.range) == line.range } }.filter { wanted.isEmpty || $0.text.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            var own: [SideRow] = lines.compactMap { line in
                let under = line.thought.flatMap { used[line.file + "#" + $0.id] }
                if side.showsOnlyUnused, under != nil { return nil }
                let pick = SidePanel.Pick.line(line)
                var row = SideRow(look: .thought, text: line.text, count: line.thought?.behind.count ?? 0, detail: under.map { "Under: " + $0 } ?? "", isOn: side.chosen.contains(pick), isFaint: under != nil, isChoice: true)
                row.press = { [weak self, weak pane] in if let self, let pane { self.choose(pick, in: pane) } }
                row.pressCount = { [weak self, weak pane] in if let self, let pane { self.showBehind(line, in: pane) } }
                return row
            }
            let loose = store.loose(in: note.file).count
            if loose > 0, wanted.isEmpty { own.append(SideRow(look: .link, text: "\(loose) passage\(loose == 1 ? "" : "s") without a thought", press: { [weak self, weak pane] in if let self, let pane { self.showSide(.loose(file: note.file), of: pane) } })) }
            guard !own.isEmpty else { continue }
            rows.append(SideRow(look: .heading, text: note.title, press: { [weak self] in self?.open(note.file, beside: true) }))
            rows += own
        }
        if rows.isEmpty { rows.append(SideRow(look: .hint, text: !wanted.isEmpty ? "None of your thoughts contain that." : notes.isEmpty ? "Link a note here with [[ and what you wrote in it shows up." : side.showsOnlyUnused ? "You have used everything here." : "You haven’t written anything in the linked notes yet.")) }
        let more = store.further(from: pane.file)
        if wanted.isEmpty, !more.isEmpty {
            rows.append(SideRow(look: .heading, text: ""))
            rows.append(SideRow(look: .hint, text: "\(more.count) more note\(more.count == 1 ? " is" : "s are") linked from these. Click to link one here."))
            rows += more.map { note in SideRow(look: .link, text: note.title, press: { [weak self, weak pane] in if let self, let pane { self.link(note, in: pane) } }) }
        }
        return (rows, notes.count)
    }

    private func behindRows(of line: OwnThought, in pane: PaneView) -> [SideRow] {
        guard let thought = line.thought else { return [] }
        var rows = [SideRow(look: .title, text: line.text)]
        for support in thought.behind {
            let remove: () -> Void = { [weak self] in
                guard let self, let new = self.attempt({ try self.store.remove(support, from: thought.id, in: line.file) }) else { return }
                self.changed(line.file, to: new)
            }
            switch support {
            case .quote(let quote): rows += quoteRows(quote, about: line.text, in: pane, remove: remove)
            case .thought(let name, _):
                guard let other = store.line(of: support) else {
                    rows.append(SideRow(look: .hint, text: "A thought in “\(name)” that isn’t there any more", remove: remove))
                    continue
                }
                rows.append(SideRow(look: .heading, text: store.note(other.file)?.title ?? name, press: { [weak self] in self?.goTo(other) }))
                rows.append(SideRow(look: .thought, text: other.text, press: { [weak self] in self?.goTo(other) }, remove: remove))
                for case .quote(let quote) in other.thought?.behind ?? [] { rows += quoteRows(quote, about: other.text, in: pane).dropFirst() }
            }
        }
        return rows
    }

    private func quoteRows(_ quote: Quote, about words: String, in pane: PaneView, isChoice: Bool = false, remove: (() -> Void)? = nil) -> [SideRow] {
        let look: () -> Void = { [weak self, weak pane] in if let self, let pane { self.look(at: quote, about: words, in: pane) } }
        let pick = SidePanel.Pick.passage(quote)
        let press = isChoice ? { [weak self, weak pane] in if let self, let pane { self.choose(pick, in: pane) } } : look
        return [SideRow(look: .heading, text: quote.title.isEmpty ? quote.url?.host() ?? "Passage" : quote.title, press: quote.url == nil ? nil : look),
                SideRow(look: .quote, text: quote.text, isOn: pane.side?.chosen.contains(pick) == true, isChoice: isChoice, press: quote.url == nil && !isChoice ? nil : press, remove: remove)]
    }

    // MARK: Going to what is behind a thought

    /// With one passage behind it, a thought goes straight to its place in the page.
    private func showBehind(_ line: OwnThought, in pane: PaneView) {
        guard let thought = line.thought else { return }
        if thought.behind.count == 1, case .quote(let quote) = thought.behind[0], quote.url != nil { return look(at: quote, about: line.text, in: pane) }
        showSide(.behind(file: line.file, id: thought.id), of: pane)
    }

    /// Opens a page at a passage: beside the note, or where it is open already.
    private func look(at quote: Quote, about words: String, in pane: PaneView) {
        guard let url = quote.url, let address = URL(string: WebPage.plain(url)) else { return }
        func isSame(_ page: WebPane) -> Bool { page.publishBar == nil && page.addresses.contains { WebPage.key($0) == WebPage.key(address) } }
        if let web = pane.web, isSame(web), pane.side == nil || pane.side?.before != .linked {
            strip.setSide(nil, for: pane)
            updateLabels(of: pane)
            return web.go(toQuote: quote.text) { [weak self] in self?.toast.show("That passage isn’t on the page any more") }
        }
        if pane.side == nil { showSide(.linked, of: pane); pane.side?.before = .page }
        guard let side = pane.side else { return }
        if side.mode != .page { side.before = side.before == .page ? .page : side.mode }
        side.mode = .page
        let page = WebPane(url: address)
        page.onFocus = { [weak self, weak pane] in if let self, let pane { self.sideGotKeyboard(of: pane) } }
        page.onChange = { [weak side, weak page] in if let side, let page, side.web === page { side.retitle(page.title.isEmpty ? page.url.host() ?? "" : page.title) } }
        page.onWrite = { [weak self, weak pane] typed, quote in if let self, let pane { self.put(typed, behind: [.quote(quote)], near: pane.text.selectedRange().location, in: pane) } }
        side.show(page, about: words)
        page.mark([quote.text])
        page.go(toQuote: quote.text) { [weak side, weak page] in if let side, let page, side.web === page { side.show(page, about: "This passage couldn’t be found on the page:\n" + quote.text) } }
    }

    /// Opens the note a thought is in, at that line.
    private func goTo(_ line: OwnThought) {
        open(line.file, beside: true)
        guard focused.file == line.file, let now = store.thoughts(in: line.file).first(where: { $0.text == line.text }) else { return }
        focused.text.setSelectedRange(NSRange(location: NSMaxRange(now.range), length: 0))
        focused.text.scrollRangeToVisible(now.range)
        focused.text.showFindIndicator(for: now.range)
    }

    func textView(_ view: NoteTextView, showBehind id: String) {
        guard let pane = strip.panes.first(where: { $0.text === view }) else { return }
        commit(pane)
        if case .behind(pane.file, id) = pane.side?.mode { return leaveSide(of: pane) }
        guard let line = store.thoughts(in: pane.file).first(where: { $0.thought?.id == id }) else { return }
        focus(pane)
        if pane.side == nil, line.thought?.behind.count == 1 { showBehind(line, in: pane) } else { showSide(.behind(file: pane.file, id: id), of: pane) }
    }

    func textView(_ view: NoteTextView, goTo support: Support) {
        guard let pane = strip.panes.first(where: { $0.text === view }), let line = store.line(of: support) else { return }
        focus(pane)
        if line.thought?.behind.isEmpty == false { showBehind(line, in: pane) } else { goTo(line) }
    }

    // MARK: Bringing thoughts together

    func textView(_ view: NoteTextView, usesClickAt place: Int, chooses: Bool) -> Bool {
        guard let pane = strip.panes.first(where: { $0.text === view }), let side = pane.side, side.mode != .page else { return false }
        commit(pane)
        guard let line = store.thoughts(in: pane.file).first(where: { NSLocationInRange(place, $0.range) }) else { return false }
        if chooses {
            choose(.line(line), in: pane)
            if focused !== pane { focus(pane) }
            window.makeFirstResponder(side.sheet) // so that what he types next is about it
            return true
        }
        guard !side.chosen.isEmpty else { return false }
        let picks = side.chosen.filter { $0 != .line(line) }, session = nextSession()
        guard let behind = supports(picks, in: pane), let new = attempt({ () -> String in
            let file = try dropping(picks, from: pane.file, session)
            return try store.add(behind, toLineAt: line.range.location, in: file, session: session)
        }) else { return true }
        store.end(session, on: new)
        side.chosen = []
        changed(pane.file, to: new)
        focus(pane)
        view.setSelectedRange(NSRange(location: NSMaxRange(line.range), length: 0))
        return true
    }

    private func writeAboutChosen(_ typed: String, in pane: PaneView) {
        guard let side = pane.side else { return }
        strip.panes.forEach(commit)
        refreshSide(of: pane)
        let picks = side.chosen
        guard !picks.isEmpty, let behind = supports(picks, in: pane) else { return Beep.play() }
        side.chosen = []
        foldedGroups.remove(pane.file)
        let caret = pane.text.selectedRange().location
        put(typed, behind: behind, near: caret <= Markdown.bodyStart(of: pane.text.string) ? nil : caret, in: pane, dropping: ownLoose(picks, in: pane.file))
    }

    private func ownLoose(_ picks: [SidePanel.Pick], in file: String) -> [Quote] {
        let loose = store.loose(in: file)
        return picks.compactMap { if case .passage(let quote) = $0, loose.contains(quote) { quote } else { nil } }
    }

    private func dropping(_ picks: [SidePanel.Pick], from file: String, _ session: Int) throws -> String {
        try ownLoose(picks, in: file).reduce(file) { try store.dropLoose($1, in: $0, session: session) }
    }

    /// Names the lines chosen, so that a sentence can point at them.
    private func supports(_ picks: [SidePanel.Pick], in pane: PaneView) -> [Support]? {
        attempt {
            try picks.compactMap { pick in
                switch pick {
                case .passage(let quote): return .quote(quote)
                case .line(let line):
                    guard let support = try store.support(at: line.range.location, in: line.file) else { return nil }
                    if store.note(line.file) == nil, let now = store.line(of: support)?.file { moved(line.file, to: now) } else { syncPanes(showing: line.file) }
                    return support
                }
            }
        }
    }

    /// Links a note at the end of this one, below its writing.
    private func link(_ note: Note, in pane: PaneView) {
        commit(pane)
        let old = pane.file, target = "[[\(store.linkTarget(for: note))]]"
        guard let new = attempt({ try store.addLink(target, to: old) }) else { return }
        changed(old, to: new)
        updateLabels(of: pane)
        refreshSide(of: pane)
    }

    /// Puts the quotes in this note's text behind the thoughts about them.
    @objc public func tuckQuotes(_ sender: Any?) {
        finishVersions(returning: versionsAreListed)
        let pane: PaneView = focused.host ?? focused, old = pane.file
        commit(pane)
        let before = store.note(old)?.text
        guard let new = attempt({ try store.tuckQuotes(in: old) }), store.note(new)?.text != before else { return Beep.play() }
        changed(old, to: new)
    }

    /// The wording that is not in the note now: the one a new version was started from, or else the one before.
    func otherWording(of pane: PaneView) -> (content: Content, title: String, number: Int, count: Int)? {
        guard pane.part == .body, let body = store.note(pane.file)?.page.body, let index = body.largePassage, let variants = body.spans[index].variants else { return nil }
        let showing = variants.showing, picked = pane.side?.wordingPicked.flatMap { $0 < variants.count && $0 != showing ? $0 : nil }
        let other = picked ?? sourceOfWriting(in: pane) ?? (showing > 0 ? showing - 1 : 1)
        guard other != showing, let version = body.version(other, of: index) else { return nil }
        return (version.content, (other < showing ? "Old wording" : "New wording") + (variants.count > 2 ? "  \(other + 1) of \(variants.count)" : ""), other, variants.count)
    }

    /// Goes to an earlier or later wording in the panel, past the one in the note, which stays as it is.
    func stepWording(_ offset: Int, in pane: PaneView) {
        commit(pane)
        guard let side = pane.side, side.mode == .wording, let now = otherWording(of: pane), let body = store.note(pane.file)?.page.body,
              let index = body.largePassage, let showing = body.spans[index].variants?.showing else { return Beep.play() }
        var next = now.number + offset
        if next == showing { next += offset }
        guard (0..<now.count).contains(next) else { return Beep.play() }
        side.wordingPicked = next
        refreshSide(of: pane)
    }

    /// Shows the note's other wording beside it, or closes it.
    @objc public func toggleWording(_ sender: Any?) {
        let pane: PaneView = focused.host ?? focused
        commit(pane)
        if pane.side?.mode == .wording { return closeSide(of: pane) }
        guard otherWording(of: pane) != nil else { return Beep.play() }
        showSide(.wording, of: pane)
    }

    // MARK: Groups and faded text

    /// Shows the thoughts under each sentence, or only the sentences.
    @objc public func toggleGroups(_ sender: Any?) {
        let file = (focused.host ?? focused).file
        foldedGroups.formSymmetricDifference([file])
        syncPanes(showing: file)
    }

    @objc public func toggleFaded(_ sender: Any?) {
        let file = (focused.host ?? focused).file
        hiddenFaded.formSymmetricDifference([file])
        syncPanes(showing: file)
    }

    /// Indents sentences under the ones above them, and draws what they bring together.
    func updateThoughts(in pane: PaneView, restyles: Bool = true) {
        guard pane.part == .body, let note = store.note(pane.file) else { return }
        let style = pane.text.style, body = note.page.body, names = store.names(of: pane.file), isFolded = foldedGroups.contains(pane.file)
        var groups: [String: ThoughtGroup] = [:], hasGroups = false
        for thought in body.spans.compactMap(\.thought) {
            let others = thought.behind.compactMap { support -> (words: String, note: String, support: Support)? in
                guard case .thought(let name, _) = support, !names.contains(name), let line = store.line(of: support) else { return nil }
                return (line.text.replacingOccurrences(of: #"^\s*(?:[-*+]|\d{1,9}[.)]) +"#, with: "", options: .regularExpression), store.note(line.file)?.title ?? name, support)
            }
            guard !others.isEmpty else { continue }
            hasGroups = true
            if !isFolded { groups[thought.id] = ThoughtGroup(others, size: style.size) }
        }
        pane.setGroups(!hasGroups ? "" : isFolded ? "Show the groups" : "Only my sentences")
        let hidesFaded = hiddenFaded.contains(pane.file) && note.hasFaded
        pane.setFaded(!note.hasFaded ? "" : hidesFaded ? "Show faded" : "Only current thoughts")
        updateWordingLabel(of: pane)
        pane.setLoose(store.loose(in: pane.file).count)
        let depths = body.depths(named: names)
        guard style.depths != depths || style.groups != groups || style.hidesGhosts != hidesFaded else { return }
        (style.depths, style.groups, style.hidesGhosts) = (depths, groups, hidesFaded)
        guard restyles else { return }
        pane.text.restyle()
        pane.text.sizeToFit()
    }
}
