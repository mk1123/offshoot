import AppKit
import OffshootCore
import UniformTypeIdentifiers

/// Pictures on a pasteboard, from a paste or a drag.
enum DroppedPictures {
    case files([URL])
    /// Files that the other app writes once they are asked for, as Photos does.
    case promises([NSFilePromiseReceiver])
    case data(Data)

    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    init?(_ board: NSPasteboard) {
        func isPicture(_ type: UTType?) -> Bool { type?.conforms(to: .image) == true && type?.conforms(to: .svg) == false }
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            guard files.allSatisfy({ isPicture(UTType(filenameExtension: $0.pathExtension)) }) else { return nil }
            self = .files(files)
        } else if let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty,
                  promises.allSatisfy({ !$0.fileTypes.isEmpty && $0.fileTypes.allSatisfy { isPicture(UTType($0) ?? UTType(filenameExtension: $0)) } }) {
            self = .promises(promises)
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            // Some apps add a picture of copied text. A browser adds the address of a copied picture.
            if let words = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty,
               words.contains(where: \.isWhitespace) || URL(string: words)?.scheme == nil { return nil }
            self = .data(data)
        } else { return nil }
    }
}

extension Workspace {
    func textView(_ view: NoteTextView, add pictures: DroppedPictures) {
        switch pictures {
        case .files(let files): link(in: view) { try files.map(store.addPicture(at:)) }
        case .data(let data): link(in: view) { [try store.addPicture(data)] }
        case .promises(let promises): receive(promises, in: view)
        }
    }

    /// Links to pictures at the caret, each on a line of its own.
    private func link(in view: NoteTextView, _ add: () throws -> [String]) {
        let paths: [String]
        do { paths = try add() } catch { return tell("The picture couldn’t be added", error.localizedDescription) }
        let text = view.string as NSString, range = view.selectedRange()
        let before = text.substring(to: range.location), after = text.substring(from: NSMaxRange(range))
        let start = before.isEmpty || before.hasSuffix("\n\n") ? "" : before.hasSuffix("\n") ? "\n" : "\n\n"
        // Undone on its own, also right after typing.
        textView(view, paste: Content(start + paths.map { "![](\($0))" }.joined(separator: "\n\n") + (after.hasPrefix("\n") ? "" : "\n\n")))
    }

    private func receive(_ promises: [NSFilePromiseReceiver], in view: NoteTextView) {
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) } catch { return tell("The picture couldn’t be added", error.localizedDescription) }
        let file = strip.panes.first { $0.text === view }?.file
        var files: [URL] = [], problem: Error?, left = promises.reduce(0) { $0 + $1.fileTypes.count }
        for promise in promises {
            promise.receivePromisedFiles(atDestination: place, options: [:], operationQueue: .main) { [weak self, weak view] url, error in
                if let error { problem = error } else { files.append(url) }
                left -= 1
                guard left == 0 else { return }
                defer { try? FileManager.default.removeItem(at: place) }
                guard let self, let view else { return }
                if let problem { return self.tell("The picture couldn’t be added", problem.localizedDescription) }
                // The files can arrive after another note was opened in the pane.
                guard self.strip.panes.contains(where: { $0.text === view && $0.file == file }) else { return self.tell("The picture wasn’t added", "Another note was opened before the picture arrived.") }
                self.link(in: view) { try files.map(self.store.addPicture(at:)) }
            }
        }
    }
}
