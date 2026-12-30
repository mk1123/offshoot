import AppKit
import OffshootCore
import OffshootStyle

/// A private build of the website with one note published in it. Its folder goes away with it.
final class PublishPreview {
    let proposal: Site.Proposal, kind: Site.Kind, page: URL
    private let folder: URL

    /// Slow, so it is made off the main thread.
    init(_ proposal: Site.Proposal, as kind: Site.Kind, keepsPrevious: Bool, site: Site) throws {
        (self.proposal, self.kind) = (proposal, kind)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-preview-" + UUID().uuidString)
        page = folder.appendingPathComponent("out/" + (kind == .home ? "index" : proposal.slug) + ".html")
        do {
            try site.preview(proposal, as: kind, keepsPrevious: keepsPrevious, in: folder)
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", "build.py", "out"]
            process.currentDirectoryURL = folder
            process.environment = ProcessInfo.processInfo.environment.merging(["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]) { $1 }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: page.path) else { throw Publisher.Failure(errorDescription: said.isEmpty ? "The page could not be built." : String(said.suffix(600))) }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    deinit { remove() }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// Clears what was left behind when the app quit with a preview open.
    static func removeLeftovers() {
        let files = FileManager.default, place = files.temporaryDirectory
        for name in (try? files.contentsOfDirectory(atPath: place.path)) ?? [] where name.hasPrefix("offshoot-preview-") { try? files.removeItem(at: place.appendingPathComponent(name)) }
    }

    /// What publishing will do, in one sentence.
    static func sentence(for proposal: Site.Proposal, as kind: Site.Kind) -> String {
        func menu(_ kind: Site.Kind) -> String { kind == .list ? "Lists" : "Writing" }
        if kind == .home { return "This replaces the text on your main page." }
        guard let old = proposal.published else { return "This adds a page under \(menu(kind))." }
        if old == .home { return "This takes the note off your main page and adds a page under \(menu(kind))." }
        return old == kind ? "This replaces the page under \(menu(kind))." : "This moves the page from \(menu(old)) to \(menu(kind))."
    }
}

/// Above a preview: what publishing will do, and the buttons for it.
final class PublishBar: NSView {
    var onRefresh: (() -> Void)?, onPublish: (() -> Void)?, onClose: (() -> Void)?
    private(set) var preview: PublishPreview
    let sentence = NSTextField(wrappingLabelWithString: ""), details = NSTextField(wrappingLabelWithString: "")
    let keeps = NSButton(checkboxWithTitle: "Keep the previous version in the list’s history", target: nil, action: nil)
    let notifies = NSButton(checkboxWithTitle: "Notify subscribers", target: nil, action: nil)
    let publish = NSButton(title: "Publish", target: nil, action: nil), refresh = NSButton(title: "Refresh", target: nil, action: nil), cancel = NSButton(title: "Close Preview", target: nil, action: nil)
    private let line = HairlineView(), notifier: Notifier?

    init(_ preview: PublishPreview, notifier: Notifier?) {
        (self.preview, self.notifier) = (preview, notifier)
        super.init(frame: .zero)
        (sentence.font, sentence.textColor) = (Theme.font(13), Theme.text)
        (details.font, details.textColor) = (Theme.font(12), Theme.secondary)
        for (button, action) in [(publish, #selector(publishClicked)), (refresh, #selector(refreshClicked)), (cancel, #selector(cancelClicked))] {
            button.bezelStyle = .rounded
            (button.target, button.action) = (self, action)
        }
        [sentence, details, keeps, notifies, publish, refresh, cancel, line].forEach(addSubview)
        // A change of wording alone is not worth a version.
        keeps.state = preview.proposal.added + preview.proposal.removed > 0 ? .on : .off
        show(preview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func show(_ preview: PublishPreview) {
        self.preview = preview
        let proposal = preview.proposal
        sentence.stringValue = PublishPreview.sentence(for: proposal, as: preview.kind)
        details.stringValue = Self.details(for: proposal)
        keeps.isHidden = !(proposal.published == .list && preview.kind == .list)
        // Only new writing is worth an email.
        notifies.isHidden = proposal.published != nil || preview.kind != .writing || notifier == nil
        notifies.isEnabled = notifier?.hasKey == true
        notifies.title = notifies.isEnabled ? "Notify subscribers" : "Notify subscribers (needs your Buttondown key)"
        superview?.needsLayout = true
    }

    func setBusy(_ busy: Bool) { [publish, refresh].forEach { $0.isEnabled = !busy } }

    private static func details(for proposal: Site.Proposal) -> String {
        func names(_ names: [String]) -> String { names.prefix(5).joined(separator: ", ") + (names.count > 5 ? " and \(names.count - 5) more" : "") }
        var lines = ["Nothing is public until you click Publish. Later edits stay private until you publish again."]
        if proposal.published == .list, proposal.added + proposal.removed > 0 { lines.append("Since you last published it: \(proposal.added) added, \(proposal.removed) removed.") }
        if !proposal.unlinked.isEmpty { lines.append("\(proposal.unlinked.count == 1 ? "1 link goes" : "\(proposal.unlinked.count) links go") to unpublished notes, so only the words will show: \(names(proposal.unlinked)).") }
        if !proposal.leftOut.isEmpty { lines.append("\(proposal.leftOut.count == 1 ? "1 link is" : "\(proposal.leftOut.count) links are") only a number and will be left out: \(names(proposal.leftOut)).") }
        if !proposal.missingPictures.isEmpty { lines.append("Pictures that can’t be found will be left out: \(names(proposal.missingPictures)).") }
        return lines.joined(separator: "\n")
    }

    /// Puts everything in its place for a width, and returns the height that takes.
    func fit(width: CGFloat) -> CGFloat {
        let inner = max(0, width - 40)
        var y: CGFloat = 4
        for label in [sentence, details] {
            let height = ceil(label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: 1000)).height)
            label.frame = NSRect(x: 20, y: y, width: inner, height: height)
            y += height + 6
        }
        for box in [keeps, notifies] where !box.isHidden { box.frame = NSRect(x: 18, y: y, width: inner, height: 20); y += 24 }
        var x: CGFloat = 14
        for button in [publish, refresh, cancel] {
            let size = button.fittingSize
            button.frame = NSRect(x: x, y: y + 2, width: size.width + 8, height: size.height)
            x = button.frame.maxX + 4
        }
        y = publish.frame.maxY + 10
        line.frame = NSRect(x: 0, y: y - 1, width: width, height: 1)
        return y
    }

    @objc private func publishClicked() { onPublish?() }
    @objc private func refreshClicked() { onRefresh?() }
    @objc private func cancelClicked() { onClose?() }
}
