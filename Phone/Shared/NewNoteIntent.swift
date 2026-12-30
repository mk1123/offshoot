import AppIntents

extension Notification.Name { static let newNote = Notification.Name("offshoot.newNote") }

/// Opens Offshoot on an empty note. It is built into the app and the widget, and iOS runs it in the app.
struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note"
    static let description = IntentDescription("Opens Offshoot on an empty note.")
    static let openAppWhenRun = true
    /// Set until the app has shown the note, for when the button is what started the app.
    @MainActor static var isWaiting = false

    @MainActor func perform() async throws -> some IntentResult {
        Self.isWaiting = true
        NotificationCenter.default.post(name: .newNote, object: nil)
        return .result()
    }
}
