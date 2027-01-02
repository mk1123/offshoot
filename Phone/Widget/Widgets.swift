import SwiftUI
import WidgetKit

@main
struct OffshootWidgets: WidgetBundle {
    var body: some Widget {
        WordsWidget()
        NewNoteControl()
        NewNoteWidget()
    }
}

/// For the two buttons at the bottom of the Lock Screen, and Control Center.
struct NewNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mkhattar.offshoot.new-note") {
            ControlWidgetButton(action: NewNoteIntent()) { Label("New Note", systemImage: "square.and.pencil") }
        }
        .displayName("New Note")
        .description("Opens an empty note.")
    }
}

/// For the row below the clock.
struct NewNoteWidget: Widget {
    struct Entry: TimelineEntry { let date = Date.now }
    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry() }
        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry()], policy: .never)) }
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.mkhattar.offshoot.new-note-widget", provider: Provider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "square.and.pencil").font(.title2)
            }
            .widgetURL(URL(string: "offshoot://new"))
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("New Note")
        .description("Opens an empty note.")
        .supportedFamilies([.accessoryCircular])
    }
}
