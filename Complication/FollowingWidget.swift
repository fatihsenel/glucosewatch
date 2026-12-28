import SwiftUI
import WidgetKit

/// Two people at a glance: a row each with their reading, coloured by their
/// own target range. With only one person followed it shows that one.
struct FollowingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseFollowing", provider: GlucoseProvider()) { entry in
            FollowingWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Following")
        .description("Readings for two people you follow.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct FollowingWidgetView: View {
    let entry: GlucoseEntry

    var body: some View {
        let rows = Array(entry.people.prefix(2))
        if rows.isEmpty {
            Text("Glucose --").font(.headline)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { person in
                    row(person)
                }
                if rows.count == 1 {
                    Text("Following one person")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ person: FollowedPerson) -> some View {
        let reading = person.reading
        let stale = reading.map { entry.date.timeIntervalSince($0.date) > GlucoseSnapshot.staleAfter } ?? true
        let range = reading.map { GlucoseRange($0.mgdl, low: person.low ?? 70, high: person.high ?? 180) }
        let tint: Color = stale ? .gray : range.map(ColorTheme.current.color) ?? .gray
        let value = reading.map { entry.unit.format($0.mgdl) } ?? "--"
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(FollowingDuo.firstName(person.name))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .strikethrough(stale)
                .fixedSize()
            if let reading, !stale, reading.trend != .unknown {
                Image(systemName: reading.trend.symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(person.name), \(value)" + (stale ? L(", no recent reading") : reading.map { ", \($0.trend.spoken)" } ?? ""))
    }
}
