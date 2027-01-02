import Foundation

/// Pages shared from other apps, which wait here until Offshoot opens.
enum SharedPages {
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.mkhattar.offshoot") }

    static func add(_ url: URL, name: String?) {
        let page = ["url": url.absoluteString, "name": name ?? ""]
        defaults?.set((defaults?.array(forKey: "pages") as? [[String: String]] ?? []).filter { $0["url"] != url.absoluteString } + [page], forKey: "pages")
    }

    /// Takes out the pages that wait, oldest first.
    static func take() -> [(url: URL, name: String?)] {
        let pages = defaults?.array(forKey: "pages") as? [[String: String]] ?? []
        defaults?.removeObject(forKey: "pages")
        return pages.compactMap { page in page["url"].flatMap(URL.init).map { ($0, page["name"]?.isEmpty == false ? page["name"] : nil) } }
    }
}
