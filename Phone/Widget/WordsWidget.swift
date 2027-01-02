import OffshootCore
import SwiftUI
import WidgetKit

/// Words written this week, with a bar for each day. A tap opens Offshoot.
struct WordsWidget: Widget {
    struct Entry: TimelineEntry { let date: Date; let days: [String: Int] }

    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now, days: [:]) }
        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
            guard context.isPreview, SharedWords.days.isEmpty else { return completion(Entry(date: .now, days: SharedWords.days)) }
            let week = WordLog.week(of: .now, in: [:]), sample = [420, 0, 610, 350, 780, 240, 510]
            completion(Entry(date: .now, days: Dictionary(uniqueKeysWithValues: zip(week, sample).filter { $0.0.date <= .now }.map { (WordLog.day($0.0.date), $0.1) })))
        }
        /// The app asks for a new one when words are added. The second entry moves on to the next day.
        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            let days = SharedWords.days, next = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
            completion(Timeline(entries: [Entry(date: .now, days: days), Entry(date: next, days: days)], policy: .atEnd))
        }
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedWords.widget, provider: Provider()) { WordsView(entry: $0) }
            .configurationDisplayName("Words This Week")
            .description("The words you wrote each day.")
            .supportedFamilies([.systemMedium, .systemSmall])
    }
}

struct WordsView: View {
    let entry: WordsWidget.Entry
    @Environment(\.widgetFamily) private var family
    private var week: [(date: Date, words: Int)] { WordLog.week(of: entry.date, in: entry.days) }

    static func short(_ words: Int) -> String { words < 1000 ? "\(words)" : (Double(words) / 1000).formatted(.number.precision(.fractionLength(words < 100_000 ? 1 : 0))) + "k" }

    var body: some View {
        let week = week, today = week.first { Calendar.current.isDate($0.date, inSameDayAs: entry.date) }?.words ?? 0
        HStack(spacing: 18) {
            VStack(spacing: 2) {
                Text(Self.short(week.reduce(0) { $0 + $1.words })).font(.system(size: 44, weight: .semibold, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                Text("words this week").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text("\(today.formatted()) today").font(.caption.weight(.medium)).foregroundStyle(.pink).padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            if family == .systemMedium { bars(week).frame(maxWidth: .infinity) }
        }
        .widgetURL(URL(string: "offshoot://open"))
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    private func bars(_ week: [(date: Date, words: Int)]) -> some View {
        let most = max(1, week.map(\.words).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 9) {
            ForEach(week, id: \.date) { day in
                let isToday = Calendar.current.isDate(day.date, inSameDayAs: entry.date), isAhead = day.date > entry.date
                VStack(spacing: 6) {
                    GeometryReader { space in
                        RoundedRectangle(cornerRadius: 3).fill(day.words > 0 ? AnyShapeStyle(.pink) : AnyShapeStyle(.quaternary))
                            .frame(height: max(4, space.size.height * CGFloat(day.words) / CGFloat(most))).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(day.date, format: .dateTime.weekday(.narrow)).font(.caption2.weight(isToday ? .bold : .medium)).foregroundStyle(isToday ? .primary : isAhead ? .tertiary : .secondary)
                }
                .accessibilityElement()
                .accessibilityLabel("\(day.date.formatted(.dateTime.weekday(.wide))), \(day.words) words")
            }
        }
    }
}
