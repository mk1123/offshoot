import Foundation

/// The words typed each day, which the app gives to its widget.
enum SharedWords {
    static let widget = "com.mkhattar.offshoot.words"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.mkhattar.offshoot") }

    /// Returns whether anything changed.
    static func save(_ days: [String: Int]) -> Bool {
        guard let defaults, days != self.days else { return false }
        defaults.set(days, forKey: "words")
        return true
    }

    static var days: [String: Int] { defaults?.dictionary(forKey: "words") as? [String: Int] ?? [:] }
}
