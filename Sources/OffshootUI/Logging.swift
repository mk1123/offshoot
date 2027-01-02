import AppKit
import OffshootCore

extension Workspace {
    /// A note needs an older copy before it is changed again, so this runs when the app starts and whenever it comes to the front.
    public func keepFirstCopies() { try? store.keepFirstCopies() }

    /// Writes what changed in the note since its last entry at its end. Claude words only the passages that were rewritten.
    @objc public func addToChangeLog(_ sender: Any?) {
        finishVersions()
        strip.panes.forEach(commit)
        let pane: PaneView = focused.host ?? focused, file = pane.file
        guard pane.noteState != .hidden, let note = store.note(file) else { return Beep.play() }
        guard let changes = store.changes(in: file) else { return toast.show("This note is new. Its changes count once it was left alone for a week.") }
        guard !changes.isEmpty else { return toast.show("Nothing has changed since the last entry") }
        let text = note.text
        guard !changes.before.isEmpty || !changes.after.isEmpty else { return log(changes.lines, in: file, comparedWith: text) }
        let plain = changes.lines + ChangeLog.plainLines(changes)
        guard !note.isPrivate else { return log(plain, in: file, comparedWith: text) }
        guard asker.hasKey else {
            log(plain, in: file, comparedWith: text)
            return toast.show("Added without Claude, which needs a key: Offshoot > Claude API Key…")
        }
        let examples = store.examples(except: file)
        questionTask?.cancel()
        questionCard.show("Writing the change log entry…", isQuestion: false, width: strip.bounds.width)
        questionTask = Task { @MainActor [weak self, asker] in
            let result: Result<[String]?, Error>
            do { result = .success(try await asker.describe(changes, examples: examples)) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled, !self.questionCard.isHidden else { return }
            self.closeQuestion()
            self.strip.panes.forEach(self.commit)
            switch result {
            case .success(let lines?):
                let all = changes.lines + lines
                all.isEmpty ? self.toast.show("Only the wording changed, so nothing was added") : self.log(all, in: file, comparedWith: text)
            case .success(nil): self.log(plain, in: file, comparedWith: text)
            case .failure(let error):
                self.log(plain, in: file, comparedWith: text)
                self.toast.show("Added without Claude. " + error.localizedDescription)
            }
        }
    }

    private func log(_ lines: [String], in file: String, comparedWith text: String) {
        guard let was = store.note(file)?.text else { return toast.show("The note was renamed or deleted, so nothing was added") }
        guard let (new, entry) = attempt({ try store.log(lines, in: file, comparedWith: text) }) else { return }
        changed(file, to: new)
        // The writer may have gone on typing while Claude wrote.
        guard was == text, let pane = strip.panes.first(where: { $0.file == new && $0.part == .body }), pane === focused else { return toast.show("Added to the change log") }
        pane.text.setSelectedRange(NSRange(location: NSMaxRange(entry), length: 0))
        pane.text.scrollRangeToVisible(entry)
    }
}
