import SwiftUI
import WidgetKit
import AppIntents
import Charts
import RelevanceKit

// watchOS 26 relevant widget: the system shows it in the Smart Stack during a
// workout, on waking up, and in the windows from `RelevantMoments` (lows, highs,
// fast changes, coming back into range, "Watch closely", a low-treatment
// recheck, the 2 hours after a meal), without the user adding it.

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
    var closeWatchUntil: Date? = nil
    /// The next 30 minutes at the current slope.
    var forecast: [Forecast.Point]? = nil
    /// When the current low or high stretch started.
    var outOfRangeSince: Date? = nil
    /// The range glucose just came back from.
    var returnedFrom: GlucoseRange? = nil
    /// Only for the bedtime moment.
    var bedtime: BedtimeCheck? = nil
}

@available(watchOS 26.0, *)
struct MomentProvider: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<GlucoseMomentIntent> {
        let snapshot = ReadingCache.load()
        guard snapshot != nil else { return WidgetRelevance([]) }
        let windows = RelevantMoments.windows(
            snapshot: snapshot, recent: HistoryStore.load(), events: EventStore.load(),
            treatment: LowTreatment.active,
            exercise: snapshot.map { LowRisk.at($0.current.date).sensitive } ?? false,
            closeWatchUntil: CloseWatchState.endsAt, sensor: snapshot?.sensor)
        var attributes = windows.map {
            WidgetRelevanceAttribute(configuration: GlucoseMomentIntent($0.moment),
                                     context: .date(range: $0.start...$0.end, kind: .default))
        }
        attributes.append(WidgetRelevanceAttribute(configuration: GlucoseMomentIntent(.workout),
                                                   context: .fitness(.workoutActive)))
        attributes.append(WidgetRelevanceAttribute(configuration: GlucoseMomentIntent(.wakeup),
                                                   context: .sleep(.wakeup)))
        attributes.append(WidgetRelevanceAttribute(configuration: GlucoseMomentIntent(.bedtime),
                                                   context: .sleep(.bedtime)))
        return WidgetRelevance(attributes)
    }

    func entry(configuration: GlucoseMomentIntent, context: Context) async throws -> MomentEntry {
        let snapshot = ReadingCache.load()
        let now = Date.now
        var minutesToLow: Int?
        var forecast: [Forecast.Point]?
        var since: Date?
        var returned: GlucoseRange?
        if let snapshot, !snapshot.isStale(at: now) {
            let recent = HistoryStore.load()
            minutesToLow = LowPrediction.minutesToLow(current: snapshot.current, recent: recent,
                                                      low: AlertLimits.limits(snapshot, at: snapshot.current.date).low,
                                                      exercise: LowRisk.at(snapshot.current.date).sensitive)
            forecast = Forecast.path(current: snapshot.current, recent: recent, now: now)
            since = RelevantMoments.outOfRangeSince(snapshot, recent: recent)
            returned = RelevantMoments.returned(snapshot, recent: recent)?.from
        }
        let meal = EventStore.load().last {
            $0.kind == .meal && $0.text != LowTreatment.eventText && $0.date <= now
                && now.timeIntervalSince($0.date) < RelevantMoments.mealWindow
        }
        let moment = configuration.moment.flatMap(RelevantMoment.init(rawValue:))
        let bedtime = moment == .bedtime
            ? BedtimeCheck.current(snapshot, readings: HistoryStore.load(), events: EventStore.load(), now: now) : nil
        return MomentEntry(date: now, moment: moment,
                           snapshot: snapshot, unit: AppGroup.unit, minutesToLow: minutesToLow,
                           treatment: LowTreatment.active, meal: meal, closeWatchUntil: CloseWatchState.endsAt,
                           forecast: forecast, outOfRangeSince: since, returnedFrom: returned, bedtime: bedtime)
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
                .widgetURL(entry.moment == .bedtime ? DeepLink.bedtimeCheck : DeepLink.history)
                .containerBackground(for: .widget) {
                    // Grey while readings are missing: the colour would be old news.
                    let stale = entry.snapshot?.isStale(at: entry.date) ?? true
                    LinearGradient(colors: [(stale ? .gray : entry.snapshot?.widgetColor ?? .gray).opacity(0.35), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        // Stands in for the user's own chart card rather than showing twice.
        .associatedKind("GlucoseChart")
        .configurationDisplayName("Glucose Moments")
        .description("Shows up in the Smart Stack by itself during workouts, lows, highs, after meals, while watching closely, at bedtime and in the morning.")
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
            // Where it's heading: only for a fresh reading with a trend.
            let forecast = stale ? [] : (entry.forecast ?? [])
            let values = (points.map(\.mgdl) + forecast.map(\.mgdl)).map { entry.unit.convert($0) }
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
                        Text(stale ? L("Last: \(s.current.date.formatted(date: .omitted, time: .shortened))")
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
                        ForEach(forecast, id: \.date) { p in
                            LineMark(x: .value("Time", p.date), y: .value("Glucose", entry.unit.convert(p.mgdl)),
                                     series: .value("Series", "forecast"))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3]))
                                .foregroundStyle(tint.opacity(0.75))
                        }
                        if let meal = entry.meal, meal.date >= since {
                            RuleMark(x: .value("Meal", meal.date))
                                .foregroundStyle(.orange.opacity(0.7))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartYScale(domain: floor...ceiling)
                    .chartXScale(domain: since...(forecast.last?.date ?? s.current.date))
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
        if entry.moment == .sensor, s.sensor != nil {
            // An ended sensor explains the missing data better than "No data".
            sensorLabel(s)
        } else if stale {
            Label(L("No data · \(ReadingAge.outage(entry.date.timeIntervalSince(s.current.date)))"),
                  systemImage: "antenna.radiowaves.left.and.right.slash").foregroundStyle(.orange)
        } else if let t = entry.treatment, entry.moment == .treatment || entry.moment == .low {
            HStack(spacing: 3) {
                Image(systemName: "timer")
                if t.recheckAt > entry.date {
                    Text(L("Recheck in"))
                    Text(timerInterval: entry.date...t.recheckAt, countsDown: true).monospacedDigit()
                } else {
                    Text(L("Recheck now"))
                }
            }
            .foregroundStyle(theme.low)
        } else if let minutes = entry.minutesToLow {
            // A clock time stays true until the next refresh; "in N min" wouldn't.
            let lowAt = s.current.date.addingTimeInterval(Double(minutes) * 60)
            HStack(spacing: 3) {
                Image(systemName: RelevantMoment.predictedLow.symbol)
                if lowAt > entry.date {
                    Text("Low by ~")
                    Text(lowAt, style: .time)
                } else {
                    Text("Low soon")
                }
            }
            .foregroundStyle(theme.low)
        } else if let moment = entry.moment {
            switch moment {
            case .meal:
                let text = entry.meal.map { m in
                    L("After meal") + (m.amount.map { " · \(Int($0.rounded())) g" } ?? "")
                } ?? L("After meal")
                Label(text, systemImage: moment.symbol).foregroundStyle(.orange)
            case .backInRange where GlucoseRange(s.current.mgdl, low: s.targetLow, high: s.targetHigh) == .inRange:
                Label(entry.returnedFrom == .high ? "Back from high" : entry.returnedFrom == .low ? "Back from low"
                        : "Back in range", systemImage: moment.symbol)
                    .foregroundStyle(theme.inRange)
            case .sensor:
                sensorLabel(s)
            case .bedtime:
                if let b = entry.bedtime, b.level != .noData {
                    Label(b.level == .calm ? "Bedtime · calm" : b.level == .some ? "Bedtime · some risk" : "Bedtime · low risk up",
                          systemImage: moment.symbol)
                        .foregroundStyle(b.level == .calm ? theme.inRange : b.level == .some ? .yellow : theme.low)
                } else {
                    Label(moment.title, systemImage: moment.symbol).foregroundStyle(.indigo)
                }
            case .closeWatch:
                if let until = entry.closeWatchUntil, until > entry.date,
                   GlucoseRange(s.current.mgdl, low: s.targetLow, high: s.targetHigh) == .inRange {
                    HStack(spacing: 3) {
                        Image(systemName: moment.symbol)
                        Text("Watching")
                        Text(timerInterval: entry.date...until, countsDown: true).monospacedDigit()
                    }
                    .foregroundStyle(.cyan)
                } else {
                    rangeLabel(s)
                }
            case .low, .high, .fastChange, .predictedLow, .backInRange:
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
        case .low: Label(L("Low") + duration(s), systemImage: RelevantMoment.low.symbol).foregroundStyle(theme.low)
        case .high: Label(L("High") + duration(s), systemImage: RelevantMoment.high.symbol).foregroundStyle(theme.high)
        case .inRange: Label(L("In range"), systemImage: "checkmark.circle.fill").foregroundStyle(theme.inRange)
        }
    }

    @ViewBuilder
    private func sensorLabel(_ s: GlucoseSnapshot) -> some View {
        if let sensor = s.sensor {
            switch sensor.status(at: entry.date) {
            case .active where entry.date < sensor.warmupEnds.addingTimeInterval(RelevantMoments.sensorReadyFor):
                Label("Sensor ready", systemImage: "checkmark.circle.fill").foregroundStyle(ColorTheme.current.inRange)
            case .expired:
                Label("Sensor ended", systemImage: RelevantMoment.sensor.symbol).foregroundStyle(.red)
            case .warmingUp(let remaining):
                Label("Warming up · \(SensorInfo.format(remaining))", systemImage: "hourglass").foregroundStyle(.yellow)
            case .active:
                HStack(spacing: 3) {
                    Image(systemName: RelevantMoment.sensor.symbol)
                    Text("Sensor ends")
                    Text(sensor.expires, style: .time)
                }
                .foregroundStyle(.orange)
            }
        } else {
            rangeLabel(s)
        }
    }

    /// " · 1h 20m" for how long it's been low or high, from 10 minutes on.
    private func duration(_ s: GlucoseSnapshot) -> String {
        guard let since = entry.outOfRangeSince else { return "" }
        let minutes = Int(s.current.date.timeIntervalSince(since) / 60)
        return minutes >= 10 ? " · " + DailyRings.minutesText(minutes) : ""
    }
}
