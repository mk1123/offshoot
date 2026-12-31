import Foundation

/// Finds what the writer's own notes say in answer to a question. A decision model picks notes and the sentence in each. It writes nothing.
/// The sizes, wording and limits were chosen by trying them on real questions.
public enum Question {
    static let passagesPerRequest = 8, mostSecondLooks = 40
    /// How likely a passage must be to be looked at alone, then for its sentence to be, and then for that to be shown.
    static let worthAnotherLook = 0.5, worthAThird = 0.45, answers = 0.55
    private static let shortest = 200, longest = 700, mostSentences = 12

    /// Some of the writer's own lines, with the sentences in them. Each sentence is exactly as it is in the note.
    public struct Passage: Equatable, Sendable {
        public let file: String
        let title: String, text: String, sentences: [String]
    }

    public struct Answer: Equatable, Sendable {
        public let file: String, sentence: String
        let title: String, likelihood: Double

        /// The sentence without list markers, emphasis and the addresses of links.
        public var words: String {
            let plain = sentence.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^>\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^([-*+]|\d+\.)\s+(\[[ xX]\] )?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
            return Emphasis.removed(from: plain)
        }
    }

    /// Whether a search is a question: words that end with a question mark.
    public static func applies(to query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.hasSuffix("?") && query.split(separator: " ").count > 1 && Related.applies(to: query)
    }

    // MARK: The writer's own words

    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text, options: .caseInsensitive) }
    /// Lines that say nothing: the title, metadata, rules, tags, pictures, and links or addresses alone.
    private static let empty = pattern(#"^\s*(# .*|-{3,}|\*{3,}|(- )?(uid|tags|source|url|author|full title|publish|publish_secret|highlighter_url|date|created from):.*|(- )?\*\*tags:\*\*.*|(#[\w/-]+\s*)+|!\[.*\]\(.*\)|((- |\d+\. )?"?\[\[[^\]]*\]\]"?)|(source: )?https?://\S+)\s*$"#)
    private static let highlight = pattern(#"\[View Highlight\]\("#)
    private static let sentenceEnd = pattern(#"(?<=[.!?])\s+(?=[A-Z"“(\[])"#)

    /// None for a private note.
    static func passages(of note: Note) -> [Passage] {
        guard !Tag.isOn(note.text, "#private") else { return [] }
        let ns = note.text as NSString
        var pieces: [[NSRange]] = [], isCallout = false
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { line, range, _, _ in
            guard let line else { return }
            let all = NSRange(location: 0, length: range.length)
            let isQuoted = line.drop { $0 == " " }.first == ">"
            // A quote holds other people's words. A callout, which starts with `> [!note]`, holds the writer's.
            if isQuoted, line.contains("[!") { isCallout = true; return }
            if !isQuoted { isCallout = false }
            guard !isQuoted || isCallout, line.contains(where: \.isLetter), empty.firstMatch(in: line, range: all) == nil, highlight.firstMatch(in: line, range: all) == nil else { return }
            let sentences = sentences(in: line).map { NSRange(location: range.location + $0.location, length: $0.length) }
            let length = pieces.last.map { $0.reduce(0) { $0 + $1.length } } ?? 0
            if length > 0, length < shortest, length + range.length < longest { pieces[pieces.count - 1] += sentences } else { pieces.append(sentences) }
        }
        return pieces.flatMap { piece in stride(from: 0, to: piece.count, by: mostSentences).map { Array(piece[$0..<min($0 + mostSentences, piece.count)]) } }
            .map { ranges in
                let sentences = ranges.map(ns.substring(with:))
                return Passage(file: note.file, title: note.title.isEmpty ? note.file : note.title, text: sentences.joined(separator: "\n"), sentences: sentences)
            }
    }

    private static func sentences(in line: String) -> [NSRange] {
        let ns = line as NSString
        var found: [NSRange] = [], start = 0
        for end in sentenceEnd.matches(in: line, range: NSRange(location: 0, length: ns.length)) where end.range.location - start >= 40 {
            found.append(NSRange(location: start, length: end.range.location - start))
            start = NSMaxRange(end.range)
        }
        if start < ns.length { found.append(NSRange(location: start, length: ns.length - start)) }
        return found
    }

    // MARK: What is asked

    private static func ask(_ instructions: String, _ yes: String, _ no: String) -> [String: Any] {
        ["type": "noul", "instructions": instructions, "criteria": ["true": yes, "false": no]]
    }

    private static func body(_ state: [String: Any], _ questions: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["model": Related.model, "state": state, "questions": questions])
    }

    /// Which of these passages may answer it.
    static func body(_ question: String, _ passages: [Passage]) throws -> Data {
        var shown: [String: Any] = [:], questions: [String: Any] = [:]
        for (index, passage) in passages.enumerated() {
            let name = "p\(index)"
            shown[name] = ["note": passage.title, "text": passage.text]
            questions[name] = ask("Would \(name) help this person answer the question from their own notes? Judge \(name) alone.",
                                  "It states something they thought, felt, decided or did that answers the question or part of it, even without naming the subject.",
                                  "It is about something else, only shares words with the question, or mentions the subject without saying anything that answers it.")
        }
        return try body(["question": question, "passages": shown], questions)
    }

    /// Whether this passage does, read alone, and which sentence of it.
    static func body(_ question: String, _ passage: Passage) throws -> Data {
        var questions: [String: Any] = ["whole": ask("Does the passage say what this person themselves thinks, feels, wants, does or learned, in a way that answers the question? Judge the passage alone.",
            "The passage contains a sentence the person could quote as their answer, or as part of it. It is about what the question asks about.",
            "Nothing in the passage answers what was asked. It is about a different subject, or a link to the question has to be guessed, or it only lists or describes things.")]
        var sentences: [String: Any] = [:]
        for (index, sentence) in passage.sentences.enumerated() {
            let name = "s\(index)"
            sentences[name] = sentence
            if passage.sentences.count > 1 {
                questions[name] = ask("Is \(name) the sentence of the passage that answers the question?", "\(name) itself says what answers the question.", "\(name) leads up to it, follows it or is about something else.")
            }
        }
        return try body(["question": question, "note": passage.title, "passage": passage.text, "sentences": sentences], questions)
    }

    /// Whether the sentence answers it. A sentence can use a word of the question in another sense.
    static func body(_ question: String, _ answer: Answer) throws -> Data {
        try body(["question": question, "note": answer.title, "quote": answer.sentence], ["quote": ask("This person asks themselves the question. Their old note holds the quote. Does the quote answer the question?",
            "The quote is about the very thing the question asks about, and tells the person something about their own view, feeling, wish, habit or experience of it.",
            "The quote is about something else, uses a word of the question in another sense, or answers only if a missing link is guessed.")])
    }

    static func checked(_ data: Data, _ answer: Answer) -> Answer? {
        values(data)?["quote"].map { Answer(file: answer.file, sentence: answer.sentence, title: answer.title, likelihood: $0) }
    }

    private static func values(_ data: Data) -> [String: Double]? {
        struct Reply: Decodable { struct Answer: Decodable { let noul: Double }; let answers: [String: Answer] }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.answers.mapValues(\.noul)
    }

    static func likelihoods(_ data: Data, of passages: [Passage]) -> [(passage: Passage, value: Double)]? {
        values(data).map { values in passages.enumerated().compactMap { index, passage in values["p\(index)"].map { (passage, $0) } } }
    }

    static func answer(_ data: Data, in passage: Passage) -> Answer? {
        guard let values = values(data), let whole = values["whole"] else { return nil }
        let best = passage.sentences.indices.max { values["s\($0)"] ?? 0 < values["s\($1)"] ?? 0 } ?? 0
        return Answer(file: passage.file, sentence: passage.sentences[best], title: passage.title, likelihood: whole)
    }

    /// The best answer in each note.
    static func best(_ answers: [Answer]) -> [String: Answer] {
        Dictionary(grouping: answers.filter { $0.likelihood >= self.answers }, by: \.file).compactMapValues { $0.max { $0.likelihood < $1.likelihood } }
    }

    // MARK: What is shown

    /// Notes that may answer it, oldest first, then the others that have its words.
    public static func groups(matching: [Note], answers: [String: Answer], in store: NoteStore) -> [Related.Group] {
        let found = answers.keys.compactMap { store.note($0) }.sorted { ($0.created, $0.file) < ($1.created, $1.file) }
        return [Related.Group(title: "May answer it, oldest first", notes: found), Related.Group(title: found.isEmpty ? nil : "Has the same words", notes: matching.filter { answers[$0.file] == nil })].filter { !$0.notes.isEmpty }
    }
}

extension NoteStore {
    /// Where the sentence is in a note, unless it has changed since.
    public static func place(of answer: Question.Answer, in text: String) -> NSRange? {
        let range = (text as NSString).range(of: answer.sentence)
        return range.location == NSNotFound ? nil : range
    }
}
