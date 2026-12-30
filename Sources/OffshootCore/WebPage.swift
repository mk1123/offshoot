import Foundation

/// A web page read beside a note. The note's text holds everything: the page's address under its title, and quotes that link back to their passages.
public enum WebPage {
    private static let bare = try! NSRegularExpression(pattern: #"^(www\.[a-z0-9-]+(\.[a-z0-9-]+)+|([a-z0-9-]+\.)+(com|org|net|edu|gov|io|ai|co|dev|app|me|uk|eu|de|fr|in))(:\d+)?([/?#]\S*)?$"#, options: .caseInsensitive)
    private static let link = try! NSRegularExpression(pattern: #"^\[[^\]]*\]\((https?://[^\s)]+)\)$"#)

    /// The address typed in the search, if it is one and not a title.
    public static func address(in query: String) -> URL? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !query.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: query), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) { return url.host()?.isEmpty == false ? url : nil }
        guard bare.firstMatch(in: query, range: NSRange(location: 0, length: (query as NSString).length)) != nil else { return nil }
        return URL(string: "https://" + query)
    }

    /// The address between the brackets of a link. Only a whole one counts, because `fast.ai` can be a title.
    public static func address(inLink target: String) -> URL? {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http") ? target : ""
        return address(in: target)
    }

    /// The text of a note with a page's address under its title. Nil when the note is about another page, or the address would not be found there.
    public static func adding(_ url: URL, to text: String) -> String? {
        if let known = address(ofNote: text) { return key(known) == key(url) ? text : nil }
        let ns = text as NSString, end = Markdown.headingText(of: text).map(NSMaxRange) ?? 0
        let rest = ns.substring(from: end).drop { $0.isNewline }
        let new = ns.substring(to: end) + (end > 0 ? "\n\n" : "") + plain(url) + (rest.hasPrefix("#place/") ? "\n\n\n\n" : "\n\n") + rest
        return address(ofNote: new) == nil ? nil : new
    }

    private static let post = try! NSRegularExpression(pattern: #"^(.+?) on X: "(.*)"$"#, options: .dotMatchesLineSeparators)

    /// A name for a page from its title. On X it is the author and the first words of the post, and nil until the page has them: its title is only "X" at first.
    public static func name(_ title: String, at url: URL) -> String? {
        guard let host = url.host()?.lowercased(), ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host) else { return title }
        let title = title.replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression)
        guard title.hasSuffix(" / X") else { return nil }
        let own = String(title.dropLast(4)), ns = own as NSString
        guard let match = post.firstMatch(in: own, range: NSRange(location: 0, length: ns.length)) else { return own }
        let words = ns.substring(with: match.range(at: 2)).split(whereSeparator: \.isWhitespace).filter { !$0.hasPrefix("https://t.co/") }, author = ns.substring(with: match.range(at: 1))
        return words.isEmpty ? "Post by \(author)" : "\(author): " + words.prefix(10).joined(separator: " ") + (words.count > 10 ? "…" : "")
    }

    /// The same for every address of one page: without the scheme, `www.`, the place in the page and tracking parameters.
    public static func key(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        let items = (parts.queryItems ?? []).filter { !$0.name.hasPrefix("utm_") && !["fbclid", "gclid"].contains($0.name) }
        parts.queryItems = items.isEmpty ? nil : items
        var host = (parts.host ?? "").lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        return host + (parts.port.map { ":\($0)" } ?? "") + path + (parts.query.map { "?" + $0 } ?? "")
    }

    /// The address without its place in the page, safe inside a Markdown link.
    public static func plain(_ url: URL) -> String {
        let text = url.absoluteString.prefix { $0 != "#" }
        return text.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    private static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    /// Selected text as a Markdown quote, with a link that browsers open at the passage.
    public static func quote(_ text: String, title: String, url: URL) -> String {
        let paragraphs = paragraphs(text)
        let words = paragraphs.flatMap { $0.split(separator: " ") }
        func encoded(_ words: some Sequence<Substring>) -> String {
            var allowed = CharacterSet(charactersIn: "a"..."z")
            allowed.insert(charactersIn: "A"..."Z")
            allowed.insert(charactersIn: "0"..."9")
            allowed.insert(charactersIn: "._~")
            return words.joined(separator: " ").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        // A passage in one piece only matches inside one paragraph; its two ends match across several.
        let place = words.count <= 10 && paragraphs.count == 1 ? encoded(words) : encoded(words.prefix(5)) + "," + encoded(words.suffix(5))
        let name = title.components(separatedBy: CharacterSet(charactersIn: "[]\n")).joined()
        return paragraphs.map { "> " + $0 }.joined(separator: "\n>\n") + "\n> [\(name)](\(plain(url))#:~:text=\(place))"
    }

    /// The paragraphs quoted from a page in a note.
    public static func quotes(in note: String, from url: URL) -> [String] {
        var found: [String] = [], block: [String] = []
        for line in Markdown.lines(of: note) {
            guard line.hasPrefix(">") else { block = []; continue }
            let text = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if let match = link.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                if let source = URL(string: (text as NSString).substring(with: match.range(at: 1))), key(source) == key(url) { found += block }
                block = []
            } else if !text.isEmpty { block.append(text) }
        }
        return found
    }

    private static let any = try! NSRegularExpression(pattern: #"https?://[^\s)>\]]+"#)

    /// The pages a text mentions, as keys.
    static func addresses(in text: String) -> Set<String> {
        guard text.contains("http") else { return [] }
        let ns = text as NSString
        return Set(any.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { URL(string: ns.substring(with: $0.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'"))) }.map(key))
    }

    /// The page a note is about: the address on a line of its own near the top.
    public static func address(ofNote text: String) -> URL? {
        Markdown.lines(of: text).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4)
            .compactMap { $0.hasPrefix("http") ? address(in: $0) : nil }.first
    }
}

extension NoteStore {
    /// The note that was made for a page.
    public func note(about url: URL) -> Note? {
        let key = WebPage.key(url)
        return notes.values.filter { !$0.isUnused && WebPage.address(ofNote: $0.text).map(WebPage.key) == key }.min { ($0.created, $0.file) < ($1.created, $1.file) }
    }
}
