#if canImport(UIKit)
import OffshootCore
import OffshootStyle
import UIKit
import UniformTypeIdentifiers

/// Opens the notes folder and shows the app once it has been read. Says so when the folder cannot be opened.
public final class StartController: UIViewController, UIDocumentPickerDelegate {
    private let samples: () throws -> URL
    private let fixed: URL?
    private let related: RelatedSearch
    private let asker: Asker
    private var folder: NotesFolder?
    public private(set) var phone: PhoneController?
    private var wantsNewNote = false
    private var toRead: (url: URL, name: String?)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let message = UILabel()
    private let retry = UIButton(configuration: .glass())
    private let choose = UIButton(configuration: .glass())
    private let problem = UIStackView()

    /// `fixed` is a folder to open instead of the chosen one, for tests.
    /// `key` is for finding related notes. Without it only text is searched.
    public init(samples: @escaping () throws -> URL, fixed: URL? = nil, key: String?, asker: Asker) {
        (self.samples, self.fixed, related, self.asker) = (samples, fixed, RelatedSearch(key: key), asker)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        message.font = Theme.font(15)
        message.textColor = Theme.text
        message.numberOfLines = 0
        message.textAlignment = .center
        retry.configuration?.title = "Try Again"
        choose.configuration?.title = "Choose Folder…"
        retry.addAction(UIAction { [weak self] _ in self?.open() }, for: .primaryActionTriggered)
        choose.addAction(UIAction { [weak self] _ in self?.pick() }, for: .primaryActionTriggered)
        [message, retry, choose].forEach(problem.addArrangedSubview)
        problem.axis = .vertical
        problem.spacing = 16
        problem.isHidden = true
        for each in [spinner, problem] {
            each.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(each)
            each.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
            each.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true
        }
        problem.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -64).isActive = true
        open()
    }

    private func open() {
        problem.isHidden = true
        do {
            guard let folder = try fixed.map(NotesFolder.init) ?? NotesFolder.chosen() else { return show(try NoteStore(folder: samples())) }
            self.folder = folder
            spinner.startAnimating()
            let store = try NoteStore(folder: folder.url, isShared: true, readsNow: false)
            let last = PhoneController.lastFile()
            var waitsForLast = true
            folder.onChange = { [weak self, weak folder] in
                guard let self, self.folder === folder, self.phone == nil else { return }
                let isReady = last.map { store.note($0) != nil || store.unreadFile(for: ($0 as NSString).deletingPathExtension) == nil && store.count > 0 } ?? (store.count > 0)
                guard isReady || self.wantsNewNote || store.unread.isEmpty || !waitsForLast && store.count > 0 else { return }
                self.spinner.stopAnimating()
                self.show(store)
            }
            folder.open(store, first: last) { [weak self, weak folder] error in
                guard let self, self.folder === folder, error != nil, self.phone == nil else { return }
                self.spinner.stopAnimating()
                self.fail()
            }
            // One slow download does not keep the other notes from being used.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak folder] in waitsForLast = false; folder?.onChange?() }
        } catch { fail() }
    }

    private func fail() {
        message.text = "Your notes folder can’t be opened.\n\nCheck that Dropbox is installed and signed in."
        problem.isHidden = false
    }

    private func show(_ store: NoteStore) {
        let phone = PhoneController(store: store, shared: folder, related: related, asker: asker)
        phone.onChooseFolder = { [weak self] in self?.pick() }
        phone.onUseSamples = NotesFolder.isChosen ? { [weak self] in NotesFolder.forget(); self?.reopen() } : nil
        self.phone = phone
        addChild(phone)
        phone.view.frame = view.bounds
        phone.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(phone.view)
        phone.didMove(toParent: self)
        if wantsNewNote { wantsNewNote = false; phone.newNote() }
        if let toRead { self.toRead = nil; DispatchQueue.main.async { phone.read(toRead.url, name: toRead.name) } } // once it is on screen
    }

    private func reopen() {
        phone?.close()
        phone?.willMove(toParent: nil)
        phone?.view.removeFromSuperview()
        phone?.removeFromParent()
        phone = nil
        folder?.close()
        folder = nil
        open()
    }

    private func pick() {
        phone?.saveNow()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        do { try NotesFolder.choose(url); reopen() } catch { fail() }
    }

    /// Waits until the folder has been read, for when the Lock Screen button is what started the app.
    public func newNote() { if let phone { phone.newNote() } else { wantsNewNote = true } }
    public func read(_ url: URL, name: String?) { if let phone { phone.read(url, name: name) } else { toRead = (url, name) } }
    public func saveNow() { phone?.saveNow() }
    public func refresh() { if let folder { folder.refresh() } else { phone?.reload() } }
}
#endif
