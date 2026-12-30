import AppKit
import OffshootCore

/// Publishes notes to the website's folder and runs the script there, which sends them to the website.
public final class Publisher {
    public static let standardFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("githubStuff/manankhattar.com")

    let site: Site
    let notifier: Notifier?
    private(set) var isWorking = false
    private let queue = DispatchQueue(label: "offshoot.publish")

    /// Call once when the app starts.
    public static func removeOldPreviews() { PublishPreview.removeLeftovers() }

    public init(folder: URL = Publisher.standardFolder, notifier: Notifier? = nil) { (site, self.notifier) = (Site(folder: folder), notifier) }

    /// Whether a folder has what publishing runs: `build.py` makes the pages and `publish.sh` sends them to GitHub.
    public static func canPublish(to folder: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("publish.sh").path) && FileManager.default.fileExists(atPath: folder.appendingPathComponent("build.py").path)
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    /// Changes the published copies off the main thread. `change` gets the step that updates the website.
    func run(_ message: String, _ change: @escaping (() throws -> Void) throws -> Void, then: @escaping (Error?) -> Void) {
        guard !isWorking else { return then(Failure(errorDescription: "Another note is still being published.")) }
        isWorking = true
        let folder = site.folder
        queue.async {
            let result = Result { try change { try Self.update(folder, message) } }
            DispatchQueue.main.async {
                self.isWorking = false
                if case .failure(let error) = result { then(error) } else { then(nil) }
            }
        }
    }

    private static func update(_ folder: URL, _ message: String) throws {
        let process = Process(), errors = Pipe()
        process.executableURL = folder.appendingPathComponent("publish.sh")
        process.arguments = [message]
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure(errorDescription: said.isEmpty ? "The website could not be updated." : String(said.suffix(600))) }
    }
}

extension Workspace {
    /// Shows the page this note would make. Nothing is public until Publish is clicked there.
    @objc public func publishNote(_ sender: Any?) {
        prepareToPublish()
        let pane: PaneView = focused.host ?? focused
        if let bar = pane.web?.publishBar { return refreshPreview(bar, in: pane) }
        makePreview(of: pane, keepsPrevious: nil) { [weak self, weak pane] preview in
            guard let self, let pane, let publisher = self.publisher else { return }
            let bar = PublishBar(preview, notifier: publisher.notifier)
            bar.onRefresh = { [weak self, weak pane, weak bar] in if let self, let pane, let bar { self.refreshPreview(bar, in: pane) } }
            bar.onClose = { [weak self, weak pane] in if let self, let pane { self.closePreview(in: pane) } }
            bar.onPublish = { [weak self, weak pane, weak bar] in if let self, let pane, let bar { self.publishPreview(bar, in: pane) } }
            self.showPreview(bar, in: pane)
        }
    }

    private func refreshPreview(_ bar: PublishBar, in pane: PaneView) {
        prepareToPublish()
        bar.setBusy(true)
        makePreview(of: pane, keepsPrevious: bar.keeps.state == .on, failed: { bar.setBusy(false) }) { [weak self, weak pane] preview in
            bar.setBusy(false)
            guard let self, let pane, pane.web?.publishBar === bar else { return }
            bar.show(preview)
            self.showPreview(bar, in: pane)
        }
    }

    /// Publishes what the preview shows. When the note has changed since, the preview is brought up to date instead.
    private func publishPreview(_ bar: PublishBar, in pane: PaneView) {
        prepareToPublish()
        guard let publisher, let note = store.note(pane.file) else { return Beep.play() }
        let shown = bar.preview
        guard let now = try? publisher.site.propose(note.file, from: store), now.text == shown.proposal.text, now.title == shown.proposal.title, now.slug == shown.proposal.slug, Site.Kind(of: note) == shown.kind else {
            refreshPreview(bar, in: pane)
            return tell("The note has changed since this preview", "The preview now shows your latest text. Look it over, then click Publish again.")
        }
        let notifies = !bar.notifies.isHidden && bar.notifies.isEnabled && bar.notifies.state == .on
        let keepsPrevious = !bar.keeps.isHidden && bar.keeps.state == .on
        closePreview(in: pane)
        publish(now, as: shown.kind, keepsPrevious: keepsPrevious, notifies: notifies)
    }

    private func makePreview(of pane: PaneView, keepsPrevious: Bool?, failed: (() -> Void)? = nil, then: @escaping (PublishPreview) -> Void) {
        func fail(_ title: String, _ text: String) { failed?(); tell(title, text) }
        guard let publisher, let note = store.note(pane.file) else { failed?(); return Beep.play() }
        let site = publisher.site
        guard site.exists else { return fail("The website’s folder is missing", "Offshoot looks for it at \(site.folder.path).") }
        guard let kind = Site.Kind(of: note) else {
            return fail("Move this note to Essays or Lists first", "A note in Essays becomes a page under Writing, and a note in Lists becomes a page under Lists. This note is in \(note.place.title). Press ⇧⌘M to move it.")
        }
        let proposal: Site.Proposal
        do { proposal = try site.propose(note.file, from: store) } catch { return fail("This note can’t be published", error.localizedDescription) }
        let keeps = keepsPrevious ?? (proposal.added + proposal.removed > 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try PublishPreview(proposal, as: kind, keepsPrevious: keeps, site: site) }
            DispatchQueue.main.async {
                switch result {
                case .success(let preview): then(preview)
                case .failure(let error): fail("The preview could not be made", error.localizedDescription)
                }
            }
        }
    }

    func publish(_ proposal: Site.Proposal, as kind: Site.Kind, keepsPrevious: Bool, notifies: Bool) {
        guard let publisher else { return }
        window.subtitle = "Publishing…"
        publisher.run("Publish \(proposal.title)", { try publisher.site.publish(proposal, as: kind, keepsPrevious: keepsPrevious, finish: $0) }) { [weak self] error in
            self?.finishedPublishing(error, "“\(proposal.title)” wasn’t published")
            guard notifies, error == nil else { return }
            publisher.notifier?.notify(slug: proposal.slug, title: proposal.title, isWanted: { publisher.site.records()[proposal.slug] != nil }) { error in
                if let error { self?.tell("“\(proposal.title)” is published, but subscribers weren’t notified", error.localizedDescription) }
            }
        }
    }

    @objc public func unpublishNote(_ sender: Any?) {
        prepareToPublish()
        guard let publisher, let note = store.note(focused.file), let copy = publisher.site.published(note, in: store) else { return Beep.play() }
        let alert = NSAlert()
        alert.messageText = "Take “\(copy.record.title)” off the website?"
        alert.informativeText = "The note stays in Offshoot. Its page and earlier versions leave the website, but remain in the website’s private Git history."
        alert.addButton(withTitle: "Unpublish")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.unpublish(copy.slug, copy.record.title) }
        }
    }

    func unpublish(_ slug: String, _ title: String) {
        guard let publisher else { return }
        publisher.run("Unpublish \(title)", { try publisher.site.unpublish(slug, finish: $0) }) { [weak self] error in
            self?.finishedPublishing(error, "“\(title)” is still on the website")
        }
    }

    private func finishedPublishing(_ error: Error?, _ title: String) {
        window.subtitle = ""
        refreshList()
        strip.panes.forEach { updateLabels(of: $0) }
        if let error { tell(title, error.localizedDescription) }
    }

    func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.beginSheetModal(for: window)
    }

    /// The menu says whether the note is on the website already.
    func validatePublishing(_ item: NSMenuItem) -> Bool {
        guard let publisher, !publisher.isWorking, focused.noteState != .hidden, let note = store.note(focused.file) else { return false }
        let isPublished = publisher.site.published(note, in: store) != nil
        if item.action == #selector(unpublishNote) { return isPublished }
        item.title = isPublished ? "Publish Changes…" : "Publish…"
        return true
    }
}
