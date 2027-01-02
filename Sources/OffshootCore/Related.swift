import Foundation

/// Finds notes by subject. Every note is put to a decision model, a few passages in each request, and the model says how likely each one belongs.
/// The sizes, wording and limits were chosen by measuring them on real searches.
public enum Related {
    public static let model = "jev-1.16.0"
    /// How likely a note must be to count as related, and as possibly related.
    public static let likely = 0.7, possible = 0.5
    static let passageLength = 2000, mostPassages = 6, passagesPerRequest = 4

    public struct Passage: Equatable, Sendable {
        public let file: String
        let title: String, tags: String, text: String
        let part: Int, parts: Int
    }

    /// Whether a search is in words that a subject can be read from, and not a tag, a link, an address or a combination.
    public static func applies(to query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.filter(\.isLetter).count >= 2 && Search.couldBeTitle(query) && WebPage.address(in: query) == nil
    }

    /// Whether a search is long enough to be a thought, which a note may already hold. Shorter ones are subjects.
    public static func isThought(_ query: String) -> Bool { applies(to: query) && !Question.applies(to: query) && query.split(separator: " ").count >= 4 }
    /// How likely a note must be to hold the same idea.
    static let same = 0.6

    // MARK: What is sent

    /// The passages of every note, except private and empty ones.
    public static func passages(of notes: [Note]) -> [Passage] {
        notes.filter { !Tag.isOn($0.text, "#private") && !$0.isEmptyDraft }.flatMap { note in
            let (text, tags) = plain(note.text)
            let pieces = split(text)
            return pieces.enumerated().map { Passage(file: note.file, title: note.title.isEmpty ? note.file : note.title, tags: tags, text: $0.element, part: $0.offset + 1, parts: pieces.count) }
        }
    }

    /// The words of a note, without its metadata. Addresses are cut down to the words in them.
    static func plain(_ note: String) -> (text: String, tags: String) {
        func cut(_ text: String, _ pattern: String, _ new: String = "") -> String { text.replacingOccurrences(of: pattern, with: new, options: .regularExpression) }
        func words(_ address: String) -> String {
            let path = cut(cut(address, #"https?://(www\.)?"#), #"[?#].*"#)
            return String(path.split { !($0.isASCII && $0.isLetter) }.filter { $0.count > 2 }.joined(separator: " ").prefix(80))
        }
        var text = Place.removed(from: note)
        if let front = Markdown.frontMatter(of: text) { text = (text as NSString).substring(from: NSMaxRange(front)) }
        var tags: [String] = []
        for match in tag.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
            let found = (text as NSString).substring(with: match.range)
            if !tags.contains(found) { tags.append(found) }
        }
        text = cut(text, #"\n---\n(uid|tags|publish|publish_secret):[\s\S]*\z"#)
        text = cut(text, #"!\[[^\]]*\]\([^)]*\)"#)
        for match in address.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).reversed() {
            let ns = text as NSString, isNamed = match.range(at: 1).location != NSNotFound
            let name = isNamed ? ns.substring(with: match.range(at: 1)) : "", url = ns.substring(with: isNamed ? match.range(at: 2) : match.range)
            text = ns.replacingCharacters(in: match.range, with: name.count > 8 ? name : (name.isEmpty ? "" : name + " ") + "(" + words(url) + ")")
        }
        text = cut(cut(text, #"\[\[\d{12}\]\]"#), #"\s+"#, " ")
        return (text.trimmingCharacters(in: .whitespaces), tags.joined(separator: " "))
    }

    private static let tag = try! NSRegularExpression(pattern: #"(?<![\w#/&\[(])#[A-Za-z][\w/-]*"#)
    private static let address = try! NSRegularExpression(pattern: #"\[([^\]]*)\]\((https?://[^)]*)\)|https?://\S+"#)

    /// Passages of about the same length. A very long note is read at places spread evenly over it.
    static func split(_ text: String) -> [String] {
        let letters = Array(text)
        var pieces = stride(from: 0, to: max(letters.count, 1), by: passageLength).map { Array(letters[$0..<min($0 + passageLength, letters.count)]) }
        if pieces.count > 1, pieces.last!.count < passageLength / 4 { let last = pieces.removeLast(); pieces[pieces.count - 1] += last }
        if pieces.count > mostPassages { pieces = (0..<mostPassages).map { pieces[Int((Double($0 * (pieces.count - 1)) / Double(mostPassages - 1)).rounded())] } }
        return pieces.map { String($0) }
    }

    /// Passages put in requests of about the same size, so that none takes much longer than the others.
    public static func requests(_ passages: [Passage]) -> [[Passage]] {
        let count = (passages.count + passagesPerRequest - 1) / passagesPerRequest
        guard count > 0 else { return [] }
        var requests = [[Passage]](repeating: [], count: count)
        for (index, passage) in passages.sorted(by: { $0.text.count > $1.text.count }).enumerated() {
            let row = index / count, place = index % count
            requests[row % 2 == 0 ? place : count - 1 - place].append(passage)
        }
        return requests
    }

    public static func body(_ query: String, _ passages: [Passage]) throws -> Data {
        var notes: [String: Any] = [:], questions: [String: Any] = [:]
        for (index, passage) in passages.enumerated() {
            let name = "note_\(index + 1)"
            var note = ["title": passage.title, "tags": passage.tags, "text": passage.text]
            if passage.parts > 1 { note["part"] = "\(passage.part) of \(passage.parts)" }
            notes[name] = note
            questions[name] = ["type": "noul", "instructions": "Does \(name) belong in a complete list of this person's notes for the search? Judge \(name) alone.", "criteria": [
                "true": "Someone gathering everything they wrote or saved on this subject would include it: it is about the subject or a narrower topic within it, whether or not it names the subject.",
                "false": "It is about another subject, mentions this one only in passing, or only shares words with the search."]]
        }
        if isThought(query) {
            for index in passages.indices {
                let name = "note_\(index + 1)"
                questions["idea_\(index + 1)"] = ["type": "noul", "instructions": "Does \(name) already hold the thought in the search? Judge \(name) alone.", "criteria": [
                    "true": "The note already holds this thought: it says the same thing in other words, or takes a clear position on the same point, including the opposite one. Someone about to write the thought down would add to this note and would not start another.",
                    "false": "The note is only about the same subject, mentions it in passing, or makes a different point."]]
            }
        }
        return try JSONSerialization.data(withJSONObject: ["model": model, "state": ["search": query, "notes": notes], "questions": questions])
    }

    /// How likely each note in a request belongs. A note counts as much as its best passage.
    public static func answers(_ data: Data, to passages: [Passage]) -> [String: Double]? { read("note", data, passages) }
    /// How likely each note already holds the thought. Empty when the search was no thought.
    static func ideas(_ data: Data, to passages: [Passage]) -> [String: Double]? { read("idea", data, passages) }

    private static func read(_ kind: String, _ data: Data, _ passages: [Passage]) -> [String: Double]? {
        struct Reply: Decodable { struct Answer: Decodable { let noul: Double }; let answers: [String: Answer] }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        var found: [String: Double] = [:]
        for (index, passage) in passages.enumerated() {
            if let answer = reply.answers["\(kind)_\(index + 1)"] { found[passage.file] = max(found[passage.file] ?? 0, answer.noul) }
        }
        return found
    }

    // MARK: What is shown

    /// Notes under one heading. The matches on text come first and have none.
    public struct Group {
        public let title: String?
        public let notes: [Note]
        public init(title: String?, notes: [Note]) { (self.title, self.notes) = (title, notes) }
    }

    /// Matches on text, then related notes, possibly related ones, and notes that only have the letters inside other words. `matching` keeps its order.
    /// Notes that already hold the idea searched for come before everything else.
    public static func groups(_ query: String, matching: [Note], answers: [String: Double], ideas: [String: Double] = [:], in store: NoteStore) -> [Group] {
        let same = ideas.filter { $0.value >= same }.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.compactMap { store.note($0.key) }.filter { !$0.isUnused }
        guard same.isEmpty else {
            let files = Set(same.map(\.file)), rest = groups(query, matching: matching.filter { !files.contains($0.file) }, answers: answers.filter { !files.contains($0.key) }, in: store)
            return [Group(title: "Same idea", notes: same)] + rest.map { Group(title: $0.title ?? "With these words", notes: $0.notes) }
        }
        guard applies(to: query) else { return [Group(title: nil, notes: matching)] }
        let search = Search(query), words = matching.filter { search.matchesWords($0.searchable) }, shown = Set(words.map(\.file))
        let found = answers.filter { !shown.contains($0.key) && $0.value >= possible }.sorted { ($0.value, $0.key) > ($1.value, $1.key) }
        func notes(_ isLikely: Bool) -> [Note] { found.filter { ($0.value >= likely) == isLikely }.compactMap { store.note($0.key) }.filter { !$0.isUnused } }
        let related = notes(true), maybe = notes(false), above = shown.union((related + maybe).map(\.file))
        return [Group(title: nil, notes: words), Group(title: "Related", notes: related), Group(title: "Possibly related", notes: maybe),
                Group(title: "Inside other words", notes: matching.filter { !above.contains($0.file) })].filter { !$0.notes.isEmpty }
    }
}
