import SwiftUI
import WidgetKit

// MARK: - Estimated A1c

struct A1cEntry: TimelineEntry {
    let date: Date
    let percent: Double?
    let forecast: Double?
    let nextLab: Date?
    let goal: Double?
    let onTrack: Bool?
    let calibrated: Bool

    init(date: Date, summary: A1cSummary?) {
        self.date = date
        percent = summary?.percent
        forecast = summary?.forecast
        nextLab = summary?.nextLab
        goal = summary?.goal
        onTrack = summary?.onTrack
        calibrated = summary?.calibration != nil
    }

    static let sample = A1cEntry(date: .now, percent: 6.8, forecast: 6.6, nextLab: .now.addingTimeInterval(30 * 86_400),
                                 goal: 7, onTrack: true, calibrated: true)

    private init(date: Date, percent: Double?, forecast: Double?, nextLab: Date?, goal: Double?, onTrack: Bool?, calibrated: Bool) {
        self.date = date
        self.percent = percent
        self.forecast = forecast
        self.nextLab = nextLab
        self.goal = goal
        self.onTrack = onTrack
        self.calibrated = calibrated
    }
}

/// Reads the stored history; it moves slowly, so a few times a day is plenty.
/// The app's refresh reloads all widgets anyway.
struct A1cProvider: TimelineProvider {
    func placeholder(in context: Context) -> A1cEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (A1cEntry) -> Void) {
        let entry = A1cEntry(date: .now, summary: A1cSummary.current())
        completion(entry.percent == nil && context.isPreview ? .sample : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<A1cEntry>) -> Void) {
        let now = Date.now
        completion(Timeline(entries: [A1cEntry(date: now, summary: A1cSummary.current(now: now))],
                            policy: .after(now.addingTimeInterval(6 * 3600))))
    }
}

struct A1cWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: A1cWidgetKind.kind, provider: A1cProvider()) { entry in
            A1cWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.stats)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Estimated A1c")
        .description("Your 90-day A1c estimate, with the next lab's forecast and your goal.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct A1cWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: A1cEntry

    private var value: String { entry.percent.map { String(format: "%.1f", $0) } ?? "–" }

    private func color(_ percent: Double?) -> Color {
        switch percent ?? 0 {
        case ..<7: return ColorTheme.current.inRange
        case ..<8: return .orange
        default: return ColorTheme.current.high
        }
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(entry.percent.map { String(format: "A1c ~%.1f%%", $0) } ?? "A1c –")
        case .accessoryCorner:
            Text("\(value)%")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(color(entry.percent))
                .widgetLabel("A1c")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("A1c").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Text("\(value)%")
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundStyle(color(entry.percent))
                        .widgetAccentable()
                    if entry.calibrated {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                if let forecast = entry.forecast, let next = entry.nextLab {
                    Text(String(format: "Lab %@ ~%.1f%%", next.formatted(.dateTime.month(.abbreviated).day()), forecast))
                        .font(.system(size: 13, weight: .semibold))
                }
                if let goal = entry.goal, let onTrack = entry.onTrack {
                    Text(String(format: "Goal %.1f%% · %@", goal, onTrack ? "on track" : "not yet"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if entry.forecast == nil {
                    Text(entry.percent == nil ? "Needs 3 days" : "90-day estimate")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -2) {
                    Text(value)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(color(entry.percent))
                        .widgetAccentable()
                    Text("A1c").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(entry.percent.map { String(format: "Estimated A1c %.1f percent", $0) } ?? "Estimated A1c not available yet")
        }
    }
}
