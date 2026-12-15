import SwiftUI
import WidgetKit
import AppIntents
import RelevanceKit

// MARK: - Estimated A1c

struct A1cEntry: TimelineEntry {
    let date: Date
    let percent: Double?
    let forecast: Double?
    let nextLab: Date?
    let goal: Double?
    let onTrack: Bool?
    let calibrated: Bool
    /// The lab week, the lab day, or a result still to add.
    var stage: A1cLabWeek.Stage = .none
    var relevance: TimelineEntryRelevance? = nil

    init(date: Date, summary: A1cSummary?, stage: A1cLabWeek.Stage = .none) {
        self.date = date
        self.stage = stage
        relevance = TimelineEntryRelevance(score: A1cLabWeek.score(stage))
        percent = summary?.percent
        forecast = summary?.forecast
        nextLab = summary?.nextLab
        goal = summary?.goal
        onTrack = summary?.onTrack
        calibrated = summary?.calibration != nil
    }

    /// A tap adds the result while one is due; otherwise it opens Stats.
    var link: URL {
        if case .addResult = stage { return DeepLink.addA1cLab }
        return DeepLink.stats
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

    /// One entry now and one each midnight around the lab, so the countdown
    /// and the Smart Stack position change on time.
    func getTimeline(in context: Context, completion: @escaping (Timeline<A1cEntry>) -> Void) {
        let now = Date.now
        let summary = A1cSummary.current(now: now)
        let nextLab = A1cPlan.nextLab, labs = A1cPlan.labs
        let dates = [now] + A1cLabWeek.changes(nextLab: nextLab, now: now)
        let entries = dates.map { date in
            A1cEntry(date: date, summary: summary,
                     stage: A1cLabWeek.stage(nextLab: nextLab, labs: labs, now: date))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(6 * 3600))))
    }
}

struct A1cWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: A1cWidgetKind.kind, provider: A1cProvider()) { entry in
            A1cWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(entry.link)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Estimated A1c")
        .description("Your 90-day A1c estimate, with the next lab's forecast and your goal.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct A1cWidgetView: View {
    @Environment(\.widgetFamily) private var envFamily
    let entry: A1cEntry
    /// The Smart Stack card is always the rectangular layout.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }

    private var value: String { entry.percent.map { String(format: "%.1f", $0) } ?? "–" }

    private func color(_ percent: Double?) -> Color {
        switch percent ?? 0 {
        case ..<7: return ColorTheme.current.inRange
        case ..<8: return .orange
        default: return ColorTheme.current.high
        }
    }

    /// The next lab, counted down in the week before it.
    @ViewBuilder private var labLine: some View {
        let forecast = (entry.forecast ?? entry.percent).map { String(format: " ~%.1f%%", $0) } ?? ""
        switch entry.stage {
        case .soon(let days):
            Text("Lab \(days == 1 ? "tomorrow" : "in \(days) days")\(forecast)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(days <= 2 ? .orange : .primary)
        case .today:
            Text("Lab today\(forecast)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
        case .addResult(let lab):
            Label("Add your \(lab.formatted(.dateTime.month(.abbreviated).day())) result", systemImage: "plus.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
        case .none:
            if let forecast = entry.forecast, let next = entry.nextLab {
                Text(String(format: "Lab %@ ~%.1f%%", next.formatted(.dateTime.month(.abbreviated).day()), forecast))
                    .font(.system(size: 13, weight: .semibold))
            }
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
                labLine

                if let goal = entry.goal, let onTrack = entry.onTrack {
                    Text(String(format: "Goal %.1f%% · %@", goal, onTrack ? "on track" : "not yet"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if entry.forecast == nil, entry.stage == .none {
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

// MARK: - Smart Stack, around the lab (watchOS 26)

/// Shows the A1c card in the Smart Stack by itself in the week before the
/// lab, on the day, and after it until the result is added, even if it was
/// never added to the stack.
@available(watchOS 26.0, *)
struct A1cMomentIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "A1c Lab"
    static let isDiscoverable = false
    init() {}
}

@available(watchOS 26.0, *)
extension A1cEntry: RelevanceEntry {}

@available(watchOS 26.0, *)
struct A1cMomentProvider: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<A1cMomentIntent> {
        let windows = A1cLabWeek.windows(nextLab: A1cPlan.nextLab, labs: A1cPlan.labs, now: .now)
        return WidgetRelevance(windows.map {
            WidgetRelevanceAttribute(configuration: A1cMomentIntent(), context: .date(range: $0, kind: .default))
        })
    }

    func entry(configuration: A1cMomentIntent, context: Context) async throws -> A1cEntry {
        let now = Date.now
        return A1cEntry(date: now, summary: A1cSummary.current(now: now),
                        stage: A1cLabWeek.stage(nextLab: A1cPlan.nextLab, labs: A1cPlan.labs, now: now))
    }

    func placeholder(context: Context) -> A1cEntry { .sample }
}

@available(watchOS 26.0, *)
struct A1cMomentWidget: Widget {
    var body: some WidgetConfiguration {
        RelevanceConfiguration(kind: A1cWidgetKind.moment, provider: A1cMomentProvider()) { entry in
            A1cWidgetView(entry: entry, familyOverride: .accessoryRectangular)
                .nightFace(entry.date)
                .widgetURL(entry.link)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [.orange.opacity(0.3), .black], startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("A1c Lab")
        .description("Shows up in the Smart Stack by itself in the week before your lab and until you add the result.")
    }
}
