import OffshootCore
import OffshootPhone
import UIKit
import WidgetKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var start: StartController? { window?.rootViewController as? StartController }

    /// Tests on made-up notes do not use the network unless they ask for it.
    private var key: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard !arguments.contains("--reset") || arguments.contains("--related") else { return nil }
        // A key built into the app is only used until one is entered.
        return SavedKey.typeSafe.value ?? Bundle.main.url(forResource: "Key/typesafe-key", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    private var asker: Asker {
        guard ProcessInfo.processInfo.arguments.contains("--reset") else { return Asker() }
        return Asker(key: { "test" }) { _ in (Data(#"{"content":[{"type":"text","text":"Who were you writing to, before you decided it was nobody?"}]}"#.utf8), 200) }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        if let fonts = Bundle.main.resourceURL?.appendingPathComponent("Fonts") { PhoneFonts.load(from: fonts) }
        let window = UIWindow(windowScene: scene)
        SampleNotes.resetIfAsked()
        PhoneController.onWords = { days in
            // iOS limits how often a widget is redrawn, so it is only asked when a number changed.
            if SharedWords.save(days) { WidgetCenter.shared.reloadTimelines(ofKind: SharedWords.widget) }
        }
        window.rootViewController = StartController(samples: SampleNotes.folder, fixed: UserDefaults.standard.string(forKey: "test-folder").map { URL(fileURLWithPath: $0) }, key: key, asker: asker)
        window.makeKeyAndVisible()
        self.window = window
        NotificationCenter.default.addObserver(self, selector: #selector(startNote), name: .newNote, object: nil)
        readShared(options.urlContexts.map(\.url))
        if NewNoteIntent.isWaiting || options.urlContexts.contains(where: { $0.url.host() == "new" }) { DispatchQueue.main.async { self.startNote() } }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) { readShared(contexts.map(\.url)); if contexts.contains(where: { $0.url.host() == "new" }) { startNote() } }
    @objc private func startNote() {
        NewNoteIntent.isWaiting = false
        start?.newNote()
    }

    func sceneWillResignActive(_ scene: UIScene) { start?.saveNow() }
    func sceneDidEnterBackground(_ scene: UIScene) { start?.saveNow() }
    func sceneWillEnterForeground(_ scene: UIScene) { start?.refresh(); readShared([]) }

    /// Opens the page shared last. `offshoot://read?url=…` names one directly.
    private func readShared(_ urls: [URL]) {
        for url in urls where url.host() == "read" {
            if let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value.flatMap(URL.init), page.scheme?.hasPrefix("http") == true { SharedPages.add(page, name: nil) }
        }
        for page in SharedPages.take() { start?.read(page.url, name: page.name) }
    }
}
