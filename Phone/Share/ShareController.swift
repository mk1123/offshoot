import UIKit
import UniformTypeIdentifiers

/// Offshoot in the Share menu. It keeps the page's address and opens the app, which makes the note.
@objc(ShareController)
final class ShareController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await share() }
    }

    private func share() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        for item in items {
            for provider in item.attachments ?? [] {
                guard let url = await Self.address(in: provider) else { continue }
                SharedPages.add(url, name: (item.attributedTitle ?? item.attributedContentText)?.string.components(separatedBy: .newlines).first.flatMap { $0.hasPrefix("http") || $0.count > 200 ? nil : $0 })
                if await openApp() { return finish() }
                return tell("Saved. Open Offshoot to read it.")
            }
        }
        tell("There is no web page to save here.")
    }

    /// Some apps share the address as text.
    private static func address(in provider: NSItemProvider) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier), let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, url.scheme?.hasPrefix("http") == true { return url }
        guard provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier), let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String else { return nil }
        let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return links?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).compactMap(\.url).first { $0.scheme?.hasPrefix("http") == true }
    }

    /// Apple gives share extensions no call for this, so it asks the app object that this view belongs to. Where that fails, the page waits.
    private func openApp() async -> Bool {
        var next: UIResponder? = self
        while let responder = next {
            if let app = responder as? UIApplication { return await app.open(URL(string: "offshoot://read")!) }
            next = responder.next
        }
        return false
    }

    private func tell(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.frame = view.bounds.insetBy(dx: 32, dy: 0)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .systemBackground
        view.addSubview(label)
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.finish() }
    }

    private func finish() { extensionContext?.completeRequest(returningItems: nil) }
}
