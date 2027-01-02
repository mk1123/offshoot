import AppKit
import OffshootStyle
import OffshootCore
import OffshootUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var workspace: Workspace!
    /// Links that started the app, opened once the notes have been read.
    private var waiting: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let fonts = Bundle.main.resourceURL?.appendingPathComponent("Fonts") { Theme.loadFonts(from: fonts) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let zettel = home.appendingPathComponent("Dropbox/zettel")
        let saved = UserDefaults.standard.string(forKey: "folder").map { URL(fileURLWithPath: $0) }
        let folder = saved ?? (FileManager.default.fileExists(atPath: zettel.path) ? zettel : home.appendingPathComponent("Offshoot"))
        Self.moveKey()
        guard open(folder.resolvingSymlinksInPath()) else { return NSApp.terminate(nil) }
        waiting.forEach(workspace.open)
        waiting = []
    }

    /// The TypeSafe key used to be a file. It moves to the Keychain, where a key entered in the app goes.
    private static func moveKey() {
        let file = URL.applicationSupportDirectory.appendingPathComponent("Offshoot/typesafe-key")
        guard let key = try? String(contentsOf: file, encoding: .utf8), SavedKey.typeSafe.value != nil || SavedKey.typeSafe.save(key) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    private func open(_ folder: URL) -> Bool {
        do {
            let next = try Workspace(folder: folder, related: RelatedSearch(key: SavedKey.typeSafe.value), asker: Asker())
            workspace?.close()
            Publisher.removeOldPreviews()
            next.publisher = Self.publisher()
            workspace = next
            workspace.keepFirstCopies()
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
        NSApp.mainMenu = AppMenu.make(for: workspace, chooseFolder: (self, #selector(chooseFolder)), chooseWebsite: #selector(chooseWebsite))
        workspace.window.setFrameAutosaveName("Workspace")
        workspace.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        workspace.showSearch(nil)
        return true
    }

    @objc private func chooseFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url, open(folder) else { return }
        UserDefaults.standard.set(folder.path, forKey: "folder")
    }

    /// Emails to subscribers link to one website, so they are only offered for its folder.
    private static func publisher() -> Publisher {
        let folder = UserDefaults.standard.string(forKey: "website").map { URL(fileURLWithPath: $0) } ?? Publisher.standardFolder
        return Publisher(folder: folder, notifier: folder.standardizedFileURL.path == Publisher.standardFolder.standardizedFileURL.path ? Notifier() : nil)
    }

    @objc private func chooseWebsite(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the folder of your website’s GitHub repository."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard Publisher.canPublish(to: folder) else {
            let alert = NSAlert()
            alert.messageText = "Offshoot can’t publish to this folder"
            alert.informativeText = "The folder needs two files: build.py, which makes the pages, and publish.sh, which sends them to GitHub."
            alert.runModal()
            return
        }
        UserDefaults.standard.set(folder.path, forKey: "website")
        workspace.publisher = Self.publisher()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if workspace == nil { waiting += urls } else { urls.forEach(workspace.open) }
    }

    /// Other apps can ask for the name of the front document. Its link is on the window.
    func application(_ sender: NSApplication, delegateHandlesKey key: String) -> Bool { key == "orderedDocuments" }
    @objc var orderedDocuments: [OpenNote] { workspace?.current.map { [OpenNote(name: $0.title)] } ?? [] }

    func applicationDidBecomeActive(_ notification: Notification) { workspace?.reload(); workspace?.keepFirstCopies() }
    func applicationWillResignActive(_ notification: Notification) { workspace?.saveNow() }
    func applicationWillTerminate(_ notification: Notification) { workspace?.close() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        workspace.window.makeKeyAndOrderFront(nil)
        return true
    }
}

@objc(OpenNote) final class OpenNote: NSObject {
    @objc let name: String
    init(name: String) { self.name = name }
    override var objectSpecifier: NSScriptObjectSpecifier? {
        guard let app = NSScriptClassDescription(for: NSApplication.self) else { return nil }
        return NSIndexSpecifier(containerClassDescription: app, containerSpecifier: nil, key: "orderedDocuments", index: 0)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
