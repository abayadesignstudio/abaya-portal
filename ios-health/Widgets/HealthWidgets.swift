import SwiftUI
import WidgetKit

// Home-screen widget: today's rings, steps and key numbers, from the summary the app last left in the
// shared keychain. It refreshes whenever the app is opened (the app syncs Garmin then).

struct HealthEntry: TimelineEntry {
    let date: Date
    let snap: HealthSnapshot
}

struct HealthProvider: TimelineProvider {
    func placeholder(in context: Context) -> HealthEntry { HealthEntry(date: Date(), snap: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (HealthEntry) -> Void) {
        completion(HealthEntry(date: Date(), snap: WidgetStore.load() ?? .sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<HealthEntry>) -> Void) {
        let entry = HealthEntry(date: Date(), snap: WidgetStore.load() ?? .empty)
        // Re-read every 30 minutes so a day change shows "Open the app to update".
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60))))
    }
}

struct HealthWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HealthEntry
    var body: some View {
        Group {
            if family == .systemSmall { HealthSmallView(snap: entry.snap) }
            else if family == .systemMedium { HealthMediumView(snap: entry.snap, now: entry.date) }
            else { HealthLargeView(snap: entry.snap, now: entry.date) }
        }
        .containerBackground(for: .widget) { HP.bg }
    }
}

struct HealthOverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HealthOverview", provider: HealthProvider()) { HealthWidgetView(entry: $0) }
            .configurationDisplayName("Blood pressure")
            .description("Where your 7-day morning average sits from normal to crisis, the estimate now, your latest reading, and the week.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct HealthWidgets: WidgetBundle {
    var body: some Widget { HealthOverviewWidget() }
}
