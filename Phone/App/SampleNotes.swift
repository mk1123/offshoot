import Foundation

/// Made-up notes to try the app with, until it opens the real folder.
enum SampleNotes {
    private static let location = URL.documentsDirectory.appendingPathComponent("Sample notes")

    /// Tests start from the same notes each time.
    static func resetIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("--reset") else { return }
        try? FileManager.default.removeItem(at: location)
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
    }

    static func folder() throws -> URL {
        let folder = location
        guard !FileManager.default.fileExists(atPath: folder.path) else { return folder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (age, (name, text)) in notes.enumerated() {
            let url = folder.appendingPathComponent(name + ".offshoot")
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600 * Double(age * age + 1))], ofItemAtPath: url.path)
        }
        return folder
    }

    private static let notes = [
        ("Third places", "# Third places\n\nWhere do people go when they are not at home or at work?\n\nThe best ones {=ask nothing of you|*expect nothing from you|want nothing from you=}. You can stay for an hour without buying much. {~I am not sure libraries count.~}\n\nWhat they have in common:\n- somewhere to sit\n- other people, but no one you must talk to\n    - a barista who knows your order is fine\n- no clock on the wall\n\nThis is close to [[Quiet cafés]] and to **why I walk**.\n\n=== overflow ===\nParks might be the oldest third place."),
        ("Ask about the trail", "# Ask about the trail\n\nIs the upper loop open in winter?\n\n#inbox"),
        ("Quiet cafés", "# Quiet cafés\n\nThe good ones play music you do not notice.\n\n1. The one by the bridge\n2. The one with the green door\n3. The one that closes at three\n\nSee [[Third places]]."),
        ("Writing ideas", "# Writing ideas\n\nA list to pick from when I sit down and have nothing.\n\n- Start with the smallest one\n- Describe a room from memory\n- Argue with something I wrote last year\n\n#topic/writing"),
        ("Essay on lists", "# Essay on lists\n\nWhy does a list calm me before I have done anything on it?\n\n#inbox"),
        ("Why I walk", "# Why I walk\n\nI notice more at three miles an hour. *Nothing* needs an answer.\n\n> The days are long but the years are short.\n"),
        ("Walking report", "# Walking report\n\nhttps://example.com/walking\n\n{#w4k9pd:They walk less now.#}\n\n#place/reading\n\n=== overflow ===\n\n\n=== passages ===\n#w4k9pd\n> People walk a third less than they did.\n[Walking](https://example.com/walking)"),
        ("Letters", "# Letters\n\nTo nobody in particular.\n"),
        ("Fonts I like", "# Fonts I like\n\nMostly the ones that keep out of the way.\n\n#topic/writing"),
    ]
}
