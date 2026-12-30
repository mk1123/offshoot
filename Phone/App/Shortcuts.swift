import AppIntents

/// Makes the same action available to Siri, Spotlight and the Action button.
struct OffshootShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewNoteIntent(), phrases: ["New note in \(.applicationName)"], shortTitle: "New Note", systemImageName: "square.and.pencil")
    }
}
