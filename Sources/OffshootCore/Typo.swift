import Foundation

/// Which words are corrected as they are typed. The Mac's spelling checker proposes a word for nearly everything it does not know, names and new words too,
/// so only the kinds of mistakes that fingers and memory make are accepted.
public enum Typo {
    public static func isClear(_ typed: String, for word: String) -> Bool {
        // A capital inside a sentence is often a name, which the caller leaves out; capitals further on are never a slip.
        guard typed.count >= 3, typed != word, typed.dropFirst().allSatisfy({ !$0.isUppercase }), typed.first?.isUppercase == word.first?.isUppercase else { return false }
        let a = Array(typed.lowercased()), b = Array(word.lowercased())
        if String(a) == "alot" { return String(b) == "a lot" }
        let apostrophes: Set<Character> = ["'", "’"]
        if a.filter({ !apostrophes.contains($0) }) == b.filter({ !apostrophes.contains($0) }) { return !a.contains(where: apostrophes.contains) } // dont, thats
        guard a.allSatisfy(\.isLetter), b.allSatisfy(\.isLetter) else { return false }
        if single(a) == single(b) { return true } // untill, occured, tommorow
        guard a.count == b.count else { return false }
        let different = a.indices.filter { a[$0] != b[$0] }
        if different.count == 2, different[1] == different[0] + 1, a[different[0]] == b[different[1]], a[different[1]] == b[different[0]] { return true } // teh, recieve
        let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
        return a.count >= 6 && different.count == 1 && vowels.contains(a[different[0]]) && vowels.contains(b[different[0]]) // seperate, definately
    }

    /// The word with each doubled letter once.
    private static func single(_ letters: [Character]) -> [Character] { letters.reduce(into: []) { if $0.last != $1 { $0.append($1) } } }

    /// The word that ends at a place, when it is one to correct: not in code, a link, a tag, an address or the lines at the top, and not a name.
    public static func word(endingAt end: Int, in text: String) -> NSRange? {
        let ns = text as NSString
        guard end > 0, end <= ns.length else { return nil }
        let line = ns.lineRange(for: NSRange(location: end - 1, length: 0))
        // Asked after every word, so only the last letters are looked at. No word to correct is longer.
        let first = max(line.location, end - 40)
        let part = ns.substring(with: NSRange(location: first, length: end - first))
        guard let match = last.firstMatch(in: part, range: NSRange(location: 0, length: end - first)), match.range.location > 0 || first == line.location else { return nil }
        let word = NSRange(location: first + match.range(at: 1).location, length: match.range(at: 1).length)
        var ticks = 0, place = line.location
        while place < word.location {
            let tick = ns.range(of: "`", options: .literal, range: NSRange(location: place, length: word.location - place))
            guard tick.location != NSNotFound else { break }
            ticks += 1; place = NSMaxRange(tick)
        }
        guard ticks.isMultiple(of: 2), Links.unfinished(caret: end, in: text) == nil else { return nil }
        if let front = Markdown.frontMatter(of: text), word.location < NSMaxRange(front) { return nil }
        if ns.substring(with: word).first?.isUppercase == true {
            let near = max(line.location, word.location - 40), start = ns.substring(with: NSRange(location: near, length: word.location - near))
            let words = start.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"“(*_>#-"))
            guard words.isEmpty || [".", "!", "?", ":"].contains(words.last!) else { return nil }
        }
        return word
    }
    private static let last = try! NSRegularExpression(pattern: #"(?:^|[\s("“]|(?<![\p{L}\p{N}_*])[*_]{1,2})(\p{L}[\p{L}'’]*)$"#)
}
