import Foundation

/// Asks Claude to say what changed in rewritten passages, in the writer's own words. Lists are compared without it.
extension ChangeLog {
    static let instructions = """
    You write entries for the change log of someone's own notes. They rewrote part of a note. Say what changed in what they think, so that years later they can see what they used to think and what they thought next.

    You get the passages as they were, the passages as they are now, and some of their other writing, which is only there to show how they write.

    Write one line for each real change in meaning, with nothing in front of it. Write as many lines as there are real changes, and no more. Each line is one of these:
    Before: "their old words". Now: what they think now.
    New: a thought they added.
    Removed: "a thought they took out".

    - Use their own words. Quote the old thought exactly, in straight double quotes, and cut it to the part that matters. Say the new thought with the words they used for it, as "I" where they write "I".
    - Be as short as you can. A line has at most 25 words. Leave out everything the reader does not need.
    - Use Removed only for a whole thought that is gone and that no other line covers. A detail or half a sentence that was cut is not a change.
    - Where the part you quote has double quotes inside it, write those as single quotes.
    - Rewording, typos, order and formatting are not changes. Leave them out.
    - Never say why something changed unless they wrote why. Add no opinion, praise, lesson or summary.
    - If a thought stayed and got an exception or a doubt, say only the exception or the doubt, as New.
    - Use plain words. No dashes between clauses, and no "not X, but Y" unless they wrote it.

    If nothing changed in meaning, reply with NONE. Otherwise reply with the lines alone.
    """

    static func message(_ changes: Changes, examples: [String]) -> String {
        func part(_ name: String, _ texts: [String]) -> String { "<\(name)>\n\(texts.joined(separator: "\n\n"))\n</\(name)>" }
        return [part("before", changes.before), part("now", changes.after), part("other_writing", examples)].joined(separator: "\n\n")
    }

    /// Claude's lines, without those that quote something the older text does not say. Nil when nothing it wrote can be used.
    static func lines(in reply: String, for changes: Changes) -> [String]? {
        if reply.trimmingCharacters(in: .whitespacesAndNewlines) == "NONE" { return [] }
        func letters(_ text: String) -> String { words(text).joined(separator: " ").replacingOccurrences(of: "'", with: "") }
        let old = " " + letters(changes.before.joined(separator: " ")) + " "
        let lines = reply.components(separatedBy: "\n").map { $0.replacingOccurrences(of: #"^\s*[-*]?\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }.filter { line in
            if line.hasPrefix("New: ") { return true }
            guard let kind = ["Before: \"", "Removed: \""].first(where: line.hasPrefix) else { return false }
            let rest = line.dropFirst(kind.count), end = kind.hasPrefix("B") ? rest.range(of: "\". Now: ")?.lowerBound : rest.lastIndex(of: "\"")
            guard let end else { return false }
            let quote = letters(String(rest[..<end]))
            return !quote.isEmpty && old.contains(" " + quote + " ")
        }
        return lines.isEmpty ? nil : lines
    }

    /// The lines for rewritten passages when Claude is not asked: the older wording, which the note no longer has.
    public static func plainLines(_ changes: Changes) -> [String] {
        changes.before.map { "Before: \"\(plain($0).replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression))\"" }
            + (changes.before.isEmpty ? changes.after.map { "New: " + plain($0).replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression) } : [])
    }
}
