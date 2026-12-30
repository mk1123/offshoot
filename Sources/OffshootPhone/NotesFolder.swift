#if canImport(UIKit)
import Foundation
import OffshootCore

/// A folder that another app, such as Dropbox, keeps in sync. Reading a file may download it, so that happens off the main thread.
public final class NotesFolder: NSObject, NSFilePresenter {
    public let url: URL
    public let presentedItemOperationQueue = OperationQueue()
    public var presentedItemURL: URL? { url }
    /// Called on the main thread after notes were read or removed.
    var onChange: (() -> Void)?
    /// The note on screen, which stays even if its file goes.
    var openFile: (() -> String)?
    /// Whether a character is being composed, during which the text must not change.
    var isBusy: (() -> Bool)?
    // Everything below but the queues is only used on the main thread.
    private var store: NoteStore?
    private var first: String?
    private var reading: Set<String> = []
    private var isTelling = false, hasTold = false
    private var waiting: DispatchWorkItem?
    private let lister = DispatchQueue(label: "offshoot.folder.list")
    private let readers = OperationQueue(), urgent = OperationQueue()
    private static let bookmark = "folder"

    public init(url: URL) {
        self.url = url
        super.init()
        readers.maxConcurrentOperationCount = 8
        urgent.maxConcurrentOperationCount = 4
        _ = url.startAccessingSecurityScopedResource() // for as long as the app runs
        NSFileCoordinator.addFilePresenter(self)
    }

    /// Stops following the folder, for when another is chosen.
    func close() { NSFileCoordinator.removeFilePresenter(self); readers.cancelAllOperations(); store = nil; url.stopAccessingSecurityScopedResource() }

    // MARK: The folder chosen

    public static var isChosen: Bool { UserDefaults.standard.data(forKey: bookmark) != nil }

    public static func chosen() throws -> NotesFolder? {
        guard let data = UserDefaults.standard.data(forKey: bookmark) else { return nil }
        var isStale = false
        let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
        let folder = NotesFolder(url: url)
        if isStale { try choose(url) }
        return folder
    }

    static func choose(_ url: URL) throws {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmark)
    }

    static func forget() { UserDefaults.standard.removeObject(forKey: bookmark) }

    // MARK: Reading

    /// Lists the folder, then reads new and changed notes several at a time: `first` if it is there, then the newest. `done` is called once listed.
    func open(_ store: NoteStore, first: String?, then done: @escaping (Error?) -> Void) {
        self.store = store
        self.first = first
        sync(then: done)
    }

    func refresh() { sync { _ in } }

    private func sync(then done: @escaping (Error?) -> Void) {
        guard let store else { return }
        let changes = store.diskChanges, start = Date()
        lister.async { [self] in
            let result = Result { try NoteStore.list(url) }
            DispatchQueue.main.async { [self] in
                // A listing made while a note was saved or renamed here is already out of date.
                guard store.diskChanges == changes else { return sync(then: done) }
                switch result {
                case .failure(let error): done(error)
                case .success(let entries):
                    let stale = store.accept(entries, keeping: Set([openFile?()].compactMap { $0 })).filter { reading.insert($0.file).inserted }
                    let sorted = stale.sorted { ($0.file == first ? 1 : 0, $0.modified ?? .distantPast) > ($1.file == first ? 1 : 0, $1.modified ?? .distantPast) }
                    if !stale.isEmpty { NSLog("folder: listed %d, %d to read, %.2f s", entries.count, stale.count, Date().timeIntervalSince(start)) }
                    for entry in sorted { read(entry, on: readers) }
                    if !stale.isEmpty { readers.addBarrierBlock { NSLog("folder: all read, %.2f s", Date().timeIntervalSince(start)) } }
                    done(nil)
                    tell()
                }
            }
        }
    }

    /// Reads one note ahead of the others, because the user asked for it.
    func readNow(_ file: String) {
        lister.async { [self] in
            guard let entry = try? NoteStore.list(url).first(where: { $0.file == file }) else { return }
            DispatchQueue.main.async { self.read(entry, on: self.urgent) }
        }
    }

    private func read(_ entry: NoteStore.Entry, on queue: OperationQueue) {
        queue.addOperation { [self] in
            let text = NoteStore.read(url.appendingPathComponent(entry.file), isShared: true)
            DispatchQueue.main.async { self.deliver(entry, text) }
        }
    }

    private func deliver(_ entry: NoteStore.Entry, _ text: String?) {
        if isBusy?() == true { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.deliver(entry, text) } }
        reading.remove(entry.file)
        if let text { store?.add(entry, text: text) }
        tell()
    }

    /// Many notes arrive close together, so what they change on screen is shown at most five times a second.
    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (hasTold ? 0.2 : 0)) { [self] in isTelling = false; hasTold = true; onChange?() }
    }

    public func presentedItemDidChange() { changed() }
    public func presentedSubitemDidChange(at url: URL) { changed() }
    public func presentedSubitemDidAppear(at url: URL) { changed() }

    private func changed() {
        DispatchQueue.main.async { [self] in
            waiting?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.refresh() }
            waiting = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
        }
    }
}
#endif
