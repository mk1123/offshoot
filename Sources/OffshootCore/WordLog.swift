import Foundation

/// How many words were typed each day. Each device writes only its own file, in a hidden folder beside the notes, so two devices never change the same one.
public final class WordLog: @unchecked Sendable {
    private let folder: URL, device: String, isShared: Bool
    private let queue = DispatchQueue(label: "offshoot.words")
    private var waiting: [String: Int] = [:] // only used on the queue

    public init(folder: URL, device: String, isShared: Bool) {
        (self.folder, self.device, self.isShared) = (folder.appendingPathComponent(".words", isDirectory: true), device, isShared)
    }

    /// Names this device's file. It is made once and kept.
    public static func device(_ defaults: UserDefaults, kind: String) -> String {
        if let name = defaults.string(forKey: "wordLogDevice") { return name }
        let name = kind + "-" + UUID().uuidString.prefix(8)
        defaults.set(name, forKey: "wordLogDevice")
        return name
    }

    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // MARK: Counting

    private static func isWord(_ character: unichar) -> Bool {
        character == 39 || character == 0x2019 || Unicode.Scalar(character).map(CharacterSet.alphanumerics.contains) ?? true // half of a pair, as in an emoji, splits nothing
    }

    private static func count(_ text: NSString) -> Int {
        var words = 0, isIn = false
        for index in 0..<text.length {
            let isPart = isWord(text.character(at: index))
            if isPart, !isIn { words += 1 }
            isIn = isPart
        }
        return words
    }

    /// The words an edit adds. Going on with a word, correcting it or deleting adds none. A link that was chosen from the list was not typed.
    public static func added(replacing range: NSRange, in text: String, with new: String) -> Int {
        guard !new.isEmpty, !new.contains("[["), !new.contains("]]") else { return 0 }
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return 0 }
        var start = range.location, end = NSMaxRange(range)
        while start > 0, isWord(ns.character(at: start - 1)) { start -= 1 }
        while end < ns.length, isWord(ns.character(at: end)) { end += 1 }
        let old = ns.substring(with: NSRange(location: start, length: end - start)) as NSString
        let after = old.replacingCharacters(in: NSRange(location: range.location - start, length: range.length), with: new) as NSString
        return max(0, count(after) - count(old))
    }

    // MARK: Keeping

    public func add(_ words: Int, on date: Date = Date()) {
        guard words > 0 else { return }
        let day = Self.day(date)
        queue.async { self.waiting[day, default: 0] += words }
    }

    private static func read(_ url: URL, isShared: Bool) -> [String: Int]? {
        NoteStore.read(url, isShared: isShared).flatMap { try? JSONDecoder().decode([String: Int].self, from: Data($0.utf8)) }
    }

    /// Writes what was counted since the last time, then calls `done` away from the main thread.
    public func save(then done: (@Sendable () -> Void)? = nil) {
        queue.async { [self] in
            defer { done?() }
            guard !waiting.isEmpty else { return }
            let url = folder.appendingPathComponent(device + ".json")
            var days = Self.read(url, isShared: isShared)
            // A file that is there but cannot be read holds earlier days, so the count waits.
            guard days != nil || !FileManager.default.fileExists(atPath: url.path) else { return }
            days = (days ?? [:]).merging(waiting, uniquingKeysWith: +)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try NoteStore.write(String(decoding: encoder.encode(days), as: UTF8.self), to: url, isShared: isShared)
                waiting = [:]
            } catch {} // tried again at the next save
        }
    }

    /// The words of every device on each day. May wait for a download, so it is called away from the main thread.
    public func total() -> [String: Int] {
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }.compactMap { Self.read($0, isShared: isShared) }.reduce(waiting) { $0.merging($1, uniquingKeysWith: +) }
        }
    }

    /// The seven days of the week a date is in, from Monday.
    public static func week(of date: Date, in days: [String: Int], calendar: Calendar = .current) -> [(date: Date, words: Int)] {
        let today = calendar.startOfDay(for: date), past = (calendar.component(.weekday, from: today) + 5) % 7
        return (0..<7).map { let date = calendar.date(byAdding: .day, value: $0 - past, to: today)!; return (date, days[day(date, calendar: calendar)] ?? 0) }
    }
}
