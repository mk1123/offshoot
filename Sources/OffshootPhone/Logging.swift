#if canImport(UIKit)
import OffshootCore
import UIKit

extension PhoneController {
    /// Writes what changed in the note since its last entry at its end.
    func addToChangeLog() {
        endWriting()
        page.resignFirstResponder()
        saveNow()
        let file = file, copies = store.copies
        guard let note = store.note(file) else { return }
        let text = note.text, name = (file as NSString).deletingPathExtension
        questionTask?.cancel()
        question.show("Looking for what changed…", isQuestion: false)
        questionTask = Task { @MainActor [weak self, store, asker] in
            let found = await Task.detached { (copies.isHere, copies.latest(name, for: text)) }.value // may wait for a download
            guard let self, !Task.isCancelled, self.file == file else { return }
            guard let old = found.1 else {
                return self.question.show(found.0 ? "This note is new. Its changes count once it was left alone for a week." : "The older copies made on your Mac haven’t reached this iPhone.", isQuestion: false)
            }
            let changes = ChangeLog.changes(from: old, to: text)
            guard !changes.isEmpty else { return self.question.show("Nothing has changed since the last entry", isQuestion: false) }
            guard let entry = try? await store.entry(for: changes, in: file, asker: asker), !Task.isCancelled, self.file == file, !self.question.isHidden else { return }
            self.closeQuestion()
            if !entry.lines.isEmpty { self.log(entry.lines, comparedWith: text) }
            if let message = entry.message { self.question.show(message, isQuestion: false) }
        }
    }

    private func log(_ lines: [String], comparedWith text: String) {
        let old = file
        guard let (new, entry) = attempt({ try store.log(lines, in: old, comparedWith: text) }) else { return }
        changed(old, to: new)
        page.scrollRangeToVisible(entry)
    }
}
#endif
