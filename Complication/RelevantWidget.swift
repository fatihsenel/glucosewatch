import SwiftUI
import WidgetKit
import AppIntents
import Charts
import RelevanceKit

// watchOS 26 relevant widget: the system shows it in the Smart Stack during a
// workout, on waking up, and in the windows from `RelevantMoments` (lows, highs,
// fast changes, a low-treatment recheck, the 2 hours after a meal), without the
// user adding it.

@available(watchOS 26.0, *)
struct GlucoseMomentIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Glucose Moment"
    static let isDiscoverable = false

    @Parameter(title: "Moment")
    var moment: String?

    init() {}
    init(_ moment: RelevantMoment) { self.moment = moment.rawValue }
}

@available(watchOS 26.0, *)
struct MomentEntry: RelevanceEntry {
    let date: Date
    let moment: RelevantMoment?
    let snapshot: GlucoseSnapshot?
    let unit: GlucoseUnit
    let minutesToLow: Int?
    let treatment: LowTreatment.Active?
    let meal: LoggedEvent?
}

@available(watchOS 26.0, *)
struct MomentProvider: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<GlucoseMomentIntent> {
        let snapshot = ReadingCache.load()
        guard snapshot != nil else { return WidgetRelevance([]) }
        let windows = RelevantMoments.windows(
            snapshot: snapshot, recent: HistoryStore.load(), events: EventStore.load(),
            treatment: LowTreatment.active,
            exercise: snapshot.map { LowRisk.at($0.current.date).sensitive } ?? false)
        var attributes = windows.map {
            WidgetRelevanceAttribute(configuration: GlucoseMomentIntent($0.moment),
                                     context: .date(range: $0.start...$0.end, kind: .default))
        }
        attributes.append(WidgetRelevanceAttribute(configuration: GlucoseMomentIntent(.workout),
                                                   context: .fitness(.workoutActive)))
        attributes.append(WidgetRelevanceAttribute(configuration: GlucoseMomentIntent(.wakeup),
                                                   context: .sleep(.wakeup)))
        return WidgetRelevance(attributes)
    }

    func entry(configuration: GlucoseMomentIntent, context: Context) async throws -> MomentEntry {
        let snapshot = ReadingCache.load()
        let now = Date.now
        var minutesToLow: Int?
        if let snapshot, !snapshot.isStale(at: now) {
            minutesToLow = LowPrediction.minutesToLow(current: snapshot.current, recent: HistoryStore.load(),
                                                      low: AlertLimits.limits(snapshot, at: snapshot.current.date).low,
                                                      exercise: LowRisk.at(snapshot.current.date).sensitive)
        }
        let meal = EventStore.load().last {
            $0.kind == .meal && $0.text != LowTreatment.eventText && $0.date <= now
                && now.timeIntervalSince($0.date) < RelevantMoments.mealWindow
        }
        return MomentEntry(date: now, moment: configuration.moment.flatMap(RelevantMoment.init(rawValue:)),
                           snapshot: snapshot, unit: AppGroup.unit, minutesToLow: minutesToLow,
                           treatment: LowTreatment.active, meal: meal)
    }

    func placeholder(context: Context) -> MomentEntry {
        MomentEntry(date: .now, moment: nil, snapshot: nil, unit: AppGroup.unit, minutesToLow: nil,
                    treatment: nil, meal: nil)
    }
}

@available(watchOS 26.0, *)
struct GlucoseMomentWidget: Widget {
    var body: some WidgetConfiguration {
        RelevanceConfiguration(kind: "GlucoseMoment", provider: MomentProvider()) { entry in
            MomentView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.history)
                .containerBackground(for: .widget) {
                    // Grey while readings are missing: the colour would be old news.
                    let stale = entry.snapshot?.isStale(at: entry.date) ?? true
                    LinearGradient(colors: [(stale ? .gray : entry.snapshot?.widgetColor ?? .gray).opacity(0.35), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Glucose Moments")
        .description("Shows up in the Smart Stack by itself during workouts, lows, highs, after meals and in the morning.")
    }
}

@available(watchOS 26.0, *)
struct MomentView: View {
    let entry: MomentEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let tint: Color = stale ? .gray : s.widgetColor
            let since = s.current.date.addingTimeInterval(-2 * 3600)
            let points = (s.history + [s.current]).filter { $0.date >= since }.sorted { $0.date < $1.date }
            let values = points.map { entry.unit.convert($0.mgdl) }
            let floor = min(values.min() ?? 0, entry.unit.convert(s.targetLow)) - entry.unit.convert(10)
            let ceiling = max(values.max() ?? 0, entry.unit.convert(s.targetHigh)) + entry.unit.convert(10)

            VStack(alignment: .leading, spacing: 3) {
                // The moment as a chip: what this card is about, at a glance.
                header(s, stale: stale)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.12)))
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(entry.unit.format(s.current.mgdl))
                                .font(.system(size: 24, weight: .heavy, design: .rounded))
                                .strikethrough(stale)
                            Image(systemName: s.current.trend.symbolName)
                                .font(.system(size: 12, weight: .black))
                        }
                        Text(stale ? "Last \(s.current.date.formatted(date: .omitted, time: .shortened))"
                                   : ReadingAge.short(entry.date.timeIntervalSince(s.current.date)))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(tint)
                    .fixedSize()

                    Chart {
                        RectangleMark(yStart: .value("Low", entry.unit.convert(s.targetLow)),
                                      yEnd: .value("High", entry.unit.convert(s.targetHigh)))
                            .foregroundStyle(ColorTheme.current.inRange.opacity(0.18))
                        GapLine(points: points, width: 2, tint: tint) { entry.unit.convert($0) }
                        // Where it is now: the end of the line, ringed.
                        PointMark(x: .value("Time", s.current.date), y: .value("Glucose", entry.unit.convert(s.current.mgdl)))
                            .symbolSize(40)
                            .foregroundStyle(tint)
                        PointMark(x: .value("Time", s.current.date), y: .value("Glucose", entry.unit.convert(s.current.mgdl)))
                            .symbolSize(12)
                            .foregroundStyle(.black)
                        if let meal = entry.meal, meal.date >= since {
                            RuleMark(x: .value("Meal", meal.date))
                                .foregroundStyle(.orange.opacity(0.7))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: floor...ceiling)
                    .chartXScale(domain: since...s.current.date)
                    .widgetAccentable()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Glucose --").font(.headline)
        }
    }

    /// What the moment is, with live details where they help.
    @ViewBuilder
    private func header(_ s: GlucoseSnapshot, stale: Bool) -> some View {
        let theme = ColorTheme.current
        if stale {
            Label("No data · \(ReadingAge.outage(entry.date.timeIntervalSince(s.current.date)))",
                  systemImage: "antenna.radiowaves.left.and.right.slash").foregroundStyle(.orange)
        } else if let t = entry.treatment, entry.moment == .treatment || entry.moment == .low {
            HStack(spacing: 3) {
                Image(systemName: "timer")
                if t.recheckAt > entry.date {
                    Text("Recheck in")
                    Text(timerInterval: entry.date...t.recheckAt, countsDown: true).monospacedDigit()
                } else {
                    Text("Recheck now")
                }
            }
            .foregroundStyle(theme.low)
        } else if let minutes = entry.minutesToLow {
            Label("Low in ~\(minutes) min", systemImage: RelevantMoment.predictedLow.symbol).foregroundStyle(theme.low)
        } else if let moment = entry.moment {
            switch moment {
            case .meal:
                let text = entry.meal.map { m in
                    "After meal" + (m.amount.map { " · \(Int($0.rounded())) g" } ?? "")
                } ?? "After meal"
                Label(text, systemImage: moment.symbol).foregroundStyle(.orange)
            case .low, .high, .fastChange, .predictedLow:
                // The state may have changed since the system picked this moment.
                rangeLabel(s)
            default:
                Label(moment.title, systemImage: moment.symbol).foregroundStyle(.white)
            }
        } else {
            rangeLabel(s)
        }
    }

    @ViewBuilder
    private func rangeLabel(_ s: GlucoseSnapshot) -> some View {
        let theme = ColorTheme.current
        switch GlucoseRange(s.current.mgdl, low: s.targetLow, high: s.targetHigh) {
        case .low: Label("Low", systemImage: RelevantMoment.low.symbol).foregroundStyle(theme.low)
        case .high: Label("High", systemImage: RelevantMoment.high.symbol).foregroundStyle(theme.high)
        case .inRange: Label("In range", systemImage: "checkmark.circle.fill").foregroundStyle(theme.inRange)
        }
    }
}
