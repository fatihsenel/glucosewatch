import SwiftUI
import WidgetKit
import Charts

struct GlucoseEntry: TimelineEntry {
    let date: Date
    let snapshot: GlucoseSnapshot?
    let unit: GlucoseUnit
    /// Close watch end, if it's running at `date`.
    var closeWatchEndsAt: Date? = nil
    var minutesToLow: Int? = nil
    /// Projected next half hour, for the chart (empty when stale or no trend).
    var forecast: [Forecast.Point] = []
    /// Today's rings, for the overview widget.
    var rings: DailyRings? = nil
    /// Today in 15-minute slots since midnight, for the Today Clock.
    var today: [GlucoseReading] = []
    /// Initials of the person shown, when the account follows more than one.
    var who: String? = nil
    /// Everyone followed, with the shown person's freshest reading, for the
    /// two-person complication.
    var people: [FollowedPerson] = []
    /// Smart Stack ordering: higher floats the widget to the top.
    var relevance: TimelineEntryRelevance? = nil
}

struct GlucoseProvider: TimelineProvider {
    /// WidgetKit allows roughly 40–70 reloads a day; 15 minutes stays inside that.
    private let reloadInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> GlucoseEntry {
        GlucoseEntry(date: .now, snapshot: nil, unit: AppGroup.unit)
    }

    func getSnapshot(in context: Context, completion: @escaping (GlucoseEntry) -> Void) {
        completion(entry(at: .now, snapshot: ReadingCache.load(), closeWatchEndsAt: CloseWatchState.endsAt))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlucoseEntry>) -> Void) {
        Task {
            var snapshot = ReadingCache.load()
            // Try a live fetch, but don't fetch again if the app just did.
            if snapshot.map({ Date.now.timeIntervalSince($0.fetchedAt) > 60 }) ?? true,
               let fresh = try? await GlucoseService.refreshCache(timeout: 10) {
                snapshot = fresh
            }
            let now = Date.now
            let closeWatch = CloseWatchState.endsAt
            // Extra entries for moments the widget should change on its own: the
            // reading going stale, and close watch ending.
            var moments = [now]
            if let snapshot, !snapshot.isStale(at: now) {
                moments.append(snapshot.current.date.addingTimeInterval(GlucoseSnapshot.staleAfter + 1))
                // The age turns orange once a reading is late.
                let late = snapshot.current.date.addingTimeInterval(SignalCheck.lateAfter + 1)
                if late > now { moments.append(late) }
            }
            if let closeWatch { moments.append(closeWatch.addingTimeInterval(1)) }
            // While readings are missing, one entry a minute until the next
            // reload, so the outage age on the face keeps counting up.
            if let snapshot {
                var t = max(now, snapshot.current.date.addingTimeInterval(GlucoseSnapshot.staleAfter + 1))
                    .addingTimeInterval(60)
                while t < now.addingTimeInterval(reloadInterval) {
                    moments.append(t)
                    t.addTimeInterval(60)
                }
            }
            if let flip = NightComplication.nextSwitch(after: now, within: reloadInterval) { moments.append(flip) }
            let history = HistoryStore.load()
            let entries = moments.sorted().map { moment in
                entry(at: moment, snapshot: snapshot, closeWatchEndsAt: closeWatch.flatMap { $0 > moment ? $0 : nil },
                      history: history)
            }
            // While close watch runs, reload when it ends rather than in 15 minutes.
            let next = min(now.addingTimeInterval(reloadInterval), closeWatch?.addingTimeInterval(2) ?? .distantFuture)
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }

    /// `history`: pass it when making many entries, so it's read once.
    func entry(at date: Date, snapshot: GlucoseSnapshot?, closeWatchEndsAt: Date?,
               history: [GlucoseReading]? = nil) -> GlucoseEntry {
        let history = history ?? HistoryStore.load()
        var minutesToLow: Int?
        var forecast: [Forecast.Point] = []
        var rings: DailyRings?
        var today: [GlucoseReading] = []
        if let snapshot {
            let stored = history + [snapshot.current]
            rings = DailyRings.today(stored, low: snapshot.targetLow,
                                     high: snapshot.targetHigh, goal: UserSettings.rangeGoal, now: date)
            let midnight = Calendar.current.startOfDay(for: date)
            today = GlucoseStats.bucketed(stored.filter { $0.date >= midnight && $0.date <= date })
        }
        if let snapshot, !snapshot.isStale(at: date) {
            let recent = history
            minutesToLow = LowPrediction.minutesToLow(current: snapshot.current, recent: recent,
                                                      low: AlertLimits.limits(snapshot, at: snapshot.current.date).low,
                                                      exercise: LowRisk.at(snapshot.current.date).sensitive)
            forecast = Forecast.path(current: snapshot.current, recent: recent, now: date) ?? []
        }
        return GlucoseEntry(
            date: date, snapshot: snapshot, unit: AppGroup.unit,
            closeWatchEndsAt: closeWatchEndsAt, minutesToLow: minutesToLow, forecast: forecast, rings: rings,
            today: today,
            who: snapshot.flatMap { Following.badge(name: $0.patientName, followed: Following.people.count) },
            people: FollowingDuo.people(Following.people, shownId: Following.chosenId, current: snapshot?.current),
            relevance: TimelineEntryRelevance(score: Self.relevanceScore(snapshot, at: date,
                                                                         closeWatch: closeWatchEndsAt != nil,
                                                                         predictedLow: minutesToLow != nil))
        )
    }

    /// 0–100. Lows and close watch top the Smart Stack; a steady in-range
    /// reading stays out of the way.
    static func relevanceScore(_ snapshot: GlucoseSnapshot?, at date: Date, closeWatch: Bool, predictedLow: Bool) -> Float {
        guard let snapshot else { return 0 }
        if closeWatch { return 100 }
        if snapshot.isStale(at: date) { return 60 }
        let value = snapshot.current.mgdl
        if value < snapshot.targetLow || predictedLow { return 100 }
        if value > snapshot.targetHigh { return 70 }
        if snapshot.current.trend == .fallingFast || snapshot.current.trend == .risingFast { return 50 }
        return 5
    }
}

struct GlucoseComplicationView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots, which run outside a watch face.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: GlucoseEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot, stale: snapshot.isStale(at: entry.date))
        } else {
            switch family {
            case .accessoryInline: Text("Glucose --")
            default: Text("--").font(.title2.bold())
            }
        }
    }

    @ViewBuilder
    private func content(_ s: GlucoseSnapshot, stale: Bool) -> some View {
        let value = entry.unit.format(s.current.mgdl)
        let tint: Color = stale ? .gray : s.widgetColor
        let signal = SignalCheck.state(s, now: entry.date)
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if !signal.isOK {
                    // A dashed rim while readings aren't arriving.
                    Circle()
                        .stroke(signal.color.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                        .padding(1)
                }
                VStack(spacing: -2) {
                    if let who = entry.who {
                        Text(who)
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Text(value)
                        .font(.system(size: entry.who == nil ? 20 : 18, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .strikethrough(stale)
                    TrendOrSignal(snapshot: s, signal: signal, size: entry.who == nil ? 12 : 10)
                }
                .foregroundStyle(tint)
            }
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(entry.who == nil ? "Glucose \(value)" : "\(s.patientName), glucose \(value)")
            .accessibilityValue(signal.spoken)

        case .accessoryCorner:
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .widgetLabel {
                    if signal.isOK {
                        Text("\(entry.who.map { "\($0) · " } ?? "")\(s.current.trend.arrow) \(s.current.date, style: .time)")
                    } else {
                        Label(signal.label, systemImage: SignalCheck.State.icon)
                            .foregroundStyle(signal.color)
                    }
                }
                .accessibilityValue(signal.spoken)

        case .accessoryInline:
            let who = entry.who.map { "\($0) " } ?? ""
            if case .lost(let minutes, _) = signal {
                Text(L("\(who)\(value) · no data \(ReadingAge.outage(Double(minutes * 60)))"))
            } else {
                Text("\(who)\(value) \(s.current.trend.arrow) · \(s.current.date, style: .time)")
            }

        default: // .accessoryRectangular
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .strikethrough(stale)
                    Image(systemName: s.current.trend.symbolName)
                        .font(.system(size: 16, weight: .bold))
                    Text(entry.unit.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(tint)
                HStack(spacing: 4) {
                    if let who = entry.who {
                        Text(who)
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 4)
                            .background(Capsule().fill(.white.opacity(0.18)))
                    }
                    ReadingAgeText(date: s.current.date)
                        .foregroundStyle(SignalCheck.state(s, now: entry.date) != .ok ? .orange : .secondary)
                }
                .font(.caption2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// "3 minutes ago": whole minutes, kept current by the system between timeline
/// reloads. Older watchOS falls back to the longer "3 min, 20 sec ago".
struct ReadingAgeText: View {
    let date: Date

    var body: some View {
        if #available(watchOS 11, *) {
            Text(.currentDate, format: .reference(to: date, allowedFields: [.hour, .minute], maxFieldCount: 1))
        } else {
            Text("\(date, style: .relative) ago")
        }
    }
}

/// Night look on the watch face, matching the app: during the night hours with
/// Night look on, full-colour complications turn dim, or dim red with the
/// red-only option. Tinted faces keep their own colours.
struct NightComplication: ViewModifier {
    let date: Date
    /// Set by the complication screenshots: draw the red look regardless.
    var forcedRed = false
    @Environment(\.widgetRenderingMode) private var mode

    func body(content: Content) -> some View {
        let night = forcedRed || (mode == .fullColor && UserSettings.nightLook && AlertLimits.isNight(date))
        let red = night && (forcedRed || UserSettings.nightRed)
        content
            .grayscale(red ? 1 : 0)
            .colorMultiply(red ? Color(red: 1, green: 0.22, blue: 0.12) : .white)
            .opacity(night ? 0.8 : 1)
    }

    /// The next time the night look switches on or off within `window`, if any.
    nonisolated static func nextSwitch(after now: Date, within window: TimeInterval, calendar: Calendar = .current) -> Date? {
        let (start, end) = NightSummary.hours
        guard start != end else { return nil }
        return [start, end].compactMap { hour in
            calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 5),
                              matchingPolicy: .nextTime)
        }
        .filter { $0.timeIntervalSince(now) < window }
        .min()
    }
}

extension View {
    func nightFace(_ date: Date) -> some View { modifier(NightComplication(date: date)) }
}

extension GlucoseSnapshot {
    var widgetColor: Color {
        ColorTheme.current.color(GlucoseRange(current.mgdl, low: targetLow, high: targetHigh))
    }
}

struct GlucoseComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseComplication", provider: GlucoseProvider()) { entry in
            GlucoseComplicationView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose")
        .description("Latest LibreLinkUp reading.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

// MARK: - Gauge

private let gaugeRange: ClosedRange<Double> = 40...300

struct GlucoseGaugeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseGauge", provider: GlucoseProvider()) { entry in
            GlucoseGaugeView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose Gauge")
        .description("Reading on a ring coloured by your target range.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

struct GlucoseGaugeView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots, which run outside a watch face.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: GlucoseEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let value = min(max(s.current.mgdl, gaugeRange.lowerBound), gaugeRange.upperBound)
            let text = entry.unit.format(s.current.mgdl)
            let gradient = stale ? Gradient(colors: [.gray, .gray]) : s.rangeGradient

            let signal = SignalCheck.state(s, now: entry.date)
            switch family {
            case .accessoryCorner:
                Text(text)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(stale ? .gray : s.widgetColor)
                    .widgetCurvesContent()
                    .widgetLabel {
                        if signal.isOK {
                            Gauge(value: value, in: gaugeRange) { EmptyView() }
                                currentValueLabel: { Text(text) }
                                minimumValueLabel: { Text(entry.unit.format(gaugeRange.lowerBound)) }
                                maximumValueLabel: { Text(entry.unit.format(gaugeRange.upperBound)) }
                                .tint(gradient)
                        } else {
                            Label(signal.label, systemImage: SignalCheck.State.icon)
                                .foregroundStyle(signal.color)
                        }
                    }
                    .accessibilityValue(signal.spoken)
            default:
                ComplicationDial(snapshot: s, text: text, stale: stale, signal: signal)
            }
        } else {
            Gauge(value: 0.0) { Text("--") }.gaugeStyle(.accessoryCircularCapacity)
        }
    }
}

/// The app's dial in small: 270° track, target band, a fill up to the
/// reading and a white marker, with the number and trend inside.
struct ComplicationDial: View {
    let snapshot: GlucoseSnapshot
    let text: String
    let stale: Bool
    var signal: SignalCheck.State = .ok

    private let sweep = 0.75
    private func fraction(_ mgdl: Double) -> Double {
        min(max((mgdl - gaugeRange.lowerBound) / (gaugeRange.upperBound - gaugeRange.lowerBound), 0), 1)
    }

    /// Dial position of the oldest reading in the last half hour.
    private var tailFrom: Double? {
        let since = snapshot.current.date.addingTimeInterval(-30 * 60)
        return snapshot.history.filter { $0.date >= since && $0.date < snapshot.current.date }
            .min { $0.date < $1.date }
            .map { fraction($0.mgdl) }
    }

    var body: some View {
        let tint: Color = stale ? .gray : snapshot.widgetColor
        let value = fraction(snapshot.current.mgdl)
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let line: CGFloat = 5
            let radius = (size - line) / 2
            ZStack {
                AccessoryWidgetBackground()
                ZStack {
                    Circle()
                        .trim(from: 0, to: sweep)
                        .stroke(.white.opacity(0.18), style: trackStyle(signal, line: line))
                    Circle()
                        .trim(from: fraction(snapshot.targetLow) * sweep, to: fraction(snapshot.targetHigh) * sweep)
                        .stroke(ColorTheme.current.inRange.opacity(0.35), style: StrokeStyle(lineWidth: line))
                    Circle()
                        .trim(from: 0, to: value * sweep)
                        .stroke(tint.opacity(signal.isOK ? 1 : 0.45), style: trackStyle(signal, line: line))
                        .widgetAccentable()
                    // Comet tail, as in the app: where the reading was over the last half hour.
                    if !stale, let tail = tailFrom, abs(tail - value) * 270 >= 4 {
                        let lo = min(tail, value), hi = max(tail, value)
                        Circle()
                            .trim(from: lo * sweep, to: hi * sweep)
                            .stroke(AngularGradient(
                                        stops: value >= tail
                                            ? [.init(color: .white.opacity(0.1), location: lo * sweep),
                                               .init(color: .white.opacity(0.9), location: hi * sweep)]
                                            : [.init(color: .white.opacity(0.9), location: lo * sweep),
                                               .init(color: .white.opacity(0.1), location: hi * sweep)],
                                        center: .center, angle: .zero),
                                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
                .rotationEffect(.degrees(135))
                .padding(1)
                Circle()
                    .fill(.white)
                    .frame(width: 7, height: 7)
                    .offset(x: radius - 1)
                    .rotationEffect(.degrees(135 + value * 270))
                VStack(spacing: -3) {
                    Text(text)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .strikethrough(stale)
                        .foregroundStyle(tint)
                        .widgetAccentable()
                    TrendOrSignal(snapshot: snapshot, signal: signal, size: 9)
                        .foregroundStyle(tint)
                }
                .padding(.horizontal, 8)
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            // Moves to each new reading where the face animates widget updates.
            .animation(.spring(response: 0.9, dampingFraction: 0.65), value: value)
        }
    }
}

extension GlucoseSnapshot {
    /// Red → green → yellow, with the hand-overs at the target bounds.
    var rangeGradient: Gradient {
        let span = gaugeRange.upperBound - gaugeRange.lowerBound
        let lo = (targetLow - gaugeRange.lowerBound) / span
        let hi = (targetHigh - gaugeRange.lowerBound) / span
        let theme = ColorTheme.current
        return Gradient(stops: [
            .init(color: theme.low, location: 0),
            .init(color: theme.low, location: max(0, lo - 0.04)),
            .init(color: theme.inRange, location: lo + 0.02),
            .init(color: theme.inRange, location: hi - 0.02),
            .init(color: theme.high, location: min(1, hi + 0.04)),
            .init(color: theme.high, location: 1),
        ])
    }
}

// MARK: - Chart (rectangular / Smart Stack)

struct GlucoseChartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseChart", provider: GlucoseProvider()) { entry in
            GlucoseChartView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.history)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.20), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Glucose Chart")
        .description("Latest reading with the last 3 hours and where it's heading.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct GlucoseChartView: View {
    let entry: GlucoseEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let tint: Color = stale ? .gray : s.widgetColor
            let since = s.current.date.addingTimeInterval(-3 * 3600)
            let points = (s.history + [s.current])
                .filter { $0.date >= since }
                .sorted { $0.date < $1.date }
            let forecast = stale ? [] : entry.forecast
            let values = (points.map(\.mgdl) + forecast.map(\.mgdl)).map { entry.unit.convert($0) }
            let floor = min(values.min() ?? 0, entry.unit.convert(s.targetLow)) - entry.unit.convert(10)
            let ceiling = max(values.max() ?? 0, entry.unit.convert(s.targetHigh)) + entry.unit.convert(10)
            let ahead = forecast.last.map { ColorTheme.current.color(GlucoseRange($0.mgdl, low: s.targetLow, high: s.targetHigh)) } ?? tint

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(entry.unit.format(s.current.mgdl))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .strikethrough(stale)
                    Image(systemName: s.current.trend.symbolName)
                        .font(.system(size: 13, weight: .bold))
                    Spacer(minLength: 2)
                    if let endsAt = entry.closeWatchEndsAt {
                        CloseWatchCountdown(endsAt: endsAt, from: entry.date)
                    } else {
                        Text(s.current.date, style: .time)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(stale ? .orange : .secondary)
                    }
                }
                .foregroundStyle(tint)

                Chart {
                    RectangleMark(
                        yStart: .value("Low", entry.unit.convert(s.targetLow)),
                        yEnd: .value("High", entry.unit.convert(s.targetHigh))
                    )
                    .foregroundStyle(ColorTheme.current.inRange.opacity(0.18))
                    GapLine(points: points, width: 2, tint: tint) { entry.unit.convert($0) }
                    // Where it's heading: band plus dashed line, as in the app.
                    ForEach(forecast, id: \.date) { p in
                        AreaMark(x: .value("Time", p.date),
                                 yStart: .value("Forecast low", max(entry.unit.convert(p.low), floor)),
                                 yEnd: .value("Forecast high", min(entry.unit.convert(p.high), ceiling)),
                                 series: .value("Series", "band"))
                            .foregroundStyle(ahead.opacity(0.25))
                        LineMark(x: .value("Time", p.date), y: .value("Glucose", entry.unit.convert(p.mgdl)),
                                 series: .value("Series", "forecast"))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3]))
                            .foregroundStyle(ahead)
                    }
                    PointMark(x: .value("Time", s.current.date),
                              y: .value("Glucose", entry.unit.convert(s.current.mgdl)))
                        .symbolSize(20)
                        .foregroundStyle(.white)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: floor...ceiling)
                .chartXScale(domain: since...(forecast.last?.date ?? s.current.date))
                .widgetAccentable()
            }
        } else {
            Text("Glucose --").font(.headline)
        }
    }
}

// MARK: - Overview (Smart Stack)

/// Reading, last 3 hours with the prediction, and today's three rings.
struct GlucoseOverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseOverview", provider: GlucoseProvider()) { entry in
            GlucoseOverviewView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.history)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.20), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Glucose Overview")
        .description("Reading, the last 3 hours with where it's heading, and today's rings.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct GlucoseOverviewView: View {
    let entry: GlucoseEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let tint: Color = stale ? .gray : s.widgetColor
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(entry.unit.format(s.current.mgdl))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .strikethrough(stale)
                        Image(systemName: s.current.trend.symbolName)
                            .font(.system(size: 11, weight: .bold))
                        Spacer(minLength: 0)
                        Text(s.current.date, style: .time)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(stale ? .orange : .secondary)
                    }
                    .foregroundStyle(tint)
                    OverviewChart(entry: entry, snapshot: s, stale: stale, tint: tint)
                }
                if let rings = entry.rings {
                    MiniRings(rings: rings)
                        .frame(width: 34, height: 34)
                }
            }
        } else {
            Text("Glucose --").font(.headline)
        }
    }
}

private struct OverviewChart: View {
    let entry: GlucoseEntry
    let snapshot: GlucoseSnapshot
    let stale: Bool
    let tint: Color

    var body: some View {
        let s = snapshot
        let since = s.current.date.addingTimeInterval(-3 * 3600)
        let points = (s.history + [s.current]).filter { $0.date >= since }.sorted { $0.date < $1.date }
        let forecast = stale ? [] : entry.forecast
        let values = (points.map(\.mgdl) + forecast.map(\.mgdl))
        let floor = min(values.min() ?? s.targetLow, s.targetLow) - 10
        let ceiling = max(values.max() ?? s.targetHigh, s.targetHigh) + 10
        Chart {
            RectangleMark(yStart: .value("Low", s.targetLow), yEnd: .value("High", s.targetHigh))
                .foregroundStyle(ColorTheme.current.inRange.opacity(0.18))
            GapLine(points: points, width: 2, tint: tint)
            ForEach(forecast, id: \.date) { p in
                AreaMark(x: .value("Time", p.date),
                         yStart: .value("Forecast low", max(p.low, floor)),
                         yEnd: .value("Forecast high", min(p.high, ceiling)),
                         series: .value("Series", "band"))
                    .foregroundStyle(tint.opacity(0.25))
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.mgdl), series: .value("Series", "forecast"))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                    .foregroundStyle(tint)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: floor...ceiling)
        .chartXScale(domain: since...(forecast.last?.date ?? s.current.date))
        .widgetAccentable()
    }
}

/// Today's range / no lows / steady rings, small.
struct MiniRings: View {
    let rings: DailyRings
    private let line: CGFloat = 3.5

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let step = line * 2 + 1.5
            ZStack {
                ring(rings.range, ColorTheme.current.inRange, size)
                ring(rings.hadLow ? min(rings.lowFree, 0.96) : rings.lowFree,
                     Color(red: 0.25, green: 0.78, blue: 1.0), size - step)
                ring(rings.steady, Color(red: 0.72, green: 0.48, blue: 1.0), size - step * 2)
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private func ring(_ p: Double, _ color: Color, _ d: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: line)
            Circle().trim(from: 0, to: min(max(p, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(line / 2)
        .frame(width: d, height: d)
    }
}

// MARK: - Status (Smart Stack)

/// Eye + "42:10" countdown.
struct CloseWatchCountdown: View {
    let endsAt: Date
    let from: Date

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "eye.fill")
            Text(timerInterval: min(from, endsAt)...endsAt, countsDown: true)
                .monospacedDigit()
                .frame(maxWidth: 38, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(.cyan)
    }
}

/// Built for the Smart Stack: reading, what's going on, and a short trace.
/// Its relevance (see `GlucoseProvider.relevanceScore`) moves it to the top
/// during lows, predicted lows and close watch.
struct GlucoseStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseStatus", provider: GlucoseProvider()) { entry in
            GlucoseStatusView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [(entry.snapshot?.widgetColor ?? .gray).opacity(0.35), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Glucose Status")
        .description("Reading, alerts and the close watch countdown. Rises to the top of the Smart Stack when it matters.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct GlucoseStatusView: View {
    let entry: GlucoseEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let tint: Color = stale ? .gray : s.widgetColor
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(entry.unit.format(s.current.mgdl))
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .strikethrough(stale)
                    Image(systemName: s.current.trend.symbolName)
                        .font(.system(size: 14, weight: .black))
                    Text(entry.unit.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(s.current.date, style: .time)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(tint)

                status(s, stale: stale)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Glucose --").font(.headline)
        }
    }

    @ViewBuilder
    private func status(_ s: GlucoseSnapshot, stale: Bool) -> some View {
        if let endsAt = entry.closeWatchEndsAt {
            HStack(spacing: 4) {
                Text("Close watch")
                Text(timerInterval: min(entry.date, endsAt)...endsAt, countsDown: true)
                    .monospacedDigit()
            }
            .foregroundStyle(.cyan)
        } else if stale {
            let age = ReadingAge.outage(entry.date.timeIntervalSince(s.current.date))
            ViewThatFits(in: .horizontal) {
                Label(L("No new readings · \(age)"), systemImage: "antenna.radiowaves.left.and.right.slash")
                Label(L("No data · \(age)"), systemImage: "antenna.radiowaves.left.and.right.slash")
            }
            .foregroundStyle(.orange)
        } else if let minutes = entry.minutesToLow {
            Label("Low in ~\(minutes) min", systemImage: "arrow.down.right.circle.fill")
                .foregroundStyle(ColorTheme.current.low)
        } else {
            let range = GlucoseRange(s.current.mgdl, low: s.targetLow, high: s.targetHigh)
            switch range {
            case .low: Label(L("Below \(entry.unit.format(s.targetLow))"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(ColorTheme.current.low)
            case .high: Label(L("Above \(entry.unit.format(s.targetHigh))"), systemImage: "arrow.up.circle.fill")
                    .foregroundStyle(ColorTheme.current.high)
            case .inRange: Label(L("In range"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(ColorTheme.current.inRange)
            }
        }
    }
}

// MARK: - Time in range today

struct RangeEntry: TimelineEntry {
    let date: Date
    /// Today's percent in range, nil without enough data yet.
    let today: Int?
    let goal: Int
    let streak: Int
    /// Last 7 days, oldest first: percent, or nil without enough data.
    let week: [Int?]
    /// Today's share low / in range / high (0…1), empty without data.
    var bands: [Double] = []
    /// Floats up the Smart Stack in the morning, as a look back at yesterday and the streak.
    var relevance: TimelineEntryRelevance? = nil
}

/// Reads only what the app already stored, so it adds no LibreLinkUp requests.
struct RangeProvider: TimelineProvider {
    func placeholder(in context: Context) -> RangeEntry {
        RangeEntry(date: .now, today: 82, goal: 70, streak: 3, week: [74, 81, 65, 90, 77, 71, 82], bands: [0.04, 0.82, 0.14])
    }

    func getSnapshot(in context: Context, completion: @escaping (RangeEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RangeEntry>) -> Void) {
        let now = Date.now
        // Also refresh just after midnight so "today" starts over.
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: now).addingTimeInterval(86_400 + 60)
        // Extra entries at 6:00 and 10:00 so the morning relevance switches on and off on time.
        var entries = [entry(at: now)]
        for hour in [6, 10] {
            if let t = calendar.date(bySettingHour: hour, minute: 0, second: 5, of: now), t > now, t < midnight {
                entries.append(entry(at: t))
            }
        }
        completion(Timeline(entries: entries, policy: .after(min(now.addingTimeInterval(30 * 60), midnight))))
    }

    private func entry(at now: Date) -> RangeEntry {
        let goal = UserSettings.rangeGoal
        guard let snapshot = ReadingCache.load()?.applyingUserTargets() else {
            return RangeEntry(date: now, today: nil, goal: goal, streak: 0, week: Array(repeating: nil, count: 7))
        }
        // Today and recent days from history, over what the app stored for older days.
        let days = RangeGoal.merge(RangeGoal.load(),
                                   RangeGoal.days(HistoryStore.load(), low: snapshot.targetLow, high: snapshot.targetHigh))
        let calendar = Calendar.current
        let today = days[RangeGoal.key(now)]
        let week: [Int?] = (0..<7).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: now)!
            guard let r = days[RangeGoal.key(day)], r.slots >= RangeGoal.minimumSlots || back == 0 else { return nil }
            return r.percent
        }
        let todaySlots = GlucoseStats.bucketed(HistoryStore.load().filter { $0.date >= calendar.startOfDay(for: now) })
        var bands: [Double] = []
        if !todaySlots.isEmpty {
            let n = Double(todaySlots.count)
            bands = [todaySlots.filter { $0.mgdl < snapshot.targetLow }.count,
                     todaySlots.filter { $0.mgdl >= snapshot.targetLow && $0.mgdl <= snapshot.targetHigh }.count,
                     todaySlots.filter { $0.mgdl > snapshot.targetHigh }.count].map { Double($0) / n }
        }
        return RangeEntry(date: now, today: today?.percent, goal: goal,
                          streak: RangeGoal.streak(days, goal: goal, today: now), week: week, bands: bands,
                          relevance: TimelineEntryRelevance(score: Self.relevanceScore(at: now, calendar: calendar)))
    }

    /// 6–10 in the morning: high, so the card is near the top of the Smart
    /// Stack when you check in for the day. Low the rest of the time.
    static func relevanceScore(at date: Date, calendar: Calendar = .current) -> Float {
        let hour = calendar.component(.hour, from: date)
        return (6..<10).contains(hour) ? 60 : 3
    }
}

struct RangeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseTimeInRange", provider: RangeProvider()) { entry in
            RangeWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.stats)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Time in Range")
        .description("Today's time in range against your goal, with your streak.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular])
    }
}

struct RangeWidgetView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots, which run outside a watch face.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: RangeEntry

    var body: some View {
        let percent = entry.today ?? 0
        let text = entry.today.map { L("\($0)%") } ?? "--"
        let met = (entry.today ?? 0) >= entry.goal
        let green = ColorTheme.current.inRange

        switch family {
        case .accessoryCorner:
            Text(text)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(green)
                .widgetCurvesContent()
                .widgetLabel {
                    Gauge(value: Double(percent), in: 0...100) { EmptyView() }
                        currentValueLabel: { Text(text) }
                        minimumValueLabel: { Text("0") }
                        maximumValueLabel: { Text("\(entry.goal)") }
                        .tint(green)
                }

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(text)
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundStyle(green)
                    Text(L("in range"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Label("\(entry.streak)", systemImage: "flame.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(entry.streak > 0 ? .orange : .secondary)
                }
                // Today: low / in range / high.
                if entry.bands.count == 3 {
                    let theme = ColorTheme.current
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            let colors = [theme.low, theme.inRange, theme.high]
                            ForEach(0..<3, id: \.self) { i in
                                if entry.bands[i] > 0 {
                                    Rectangle().fill(colors[i]).frame(width: max(2, (geo.size.width - 2) * entry.bands[i]))
                                }
                            }
                        }
                    }
                    .frame(height: 4)
                    .clipShape(Capsule())
                }
                // Last 7 days: bar height is the percent, the line is the goal.
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(entry.week.enumerated()), id: \.offset) { _, value in
                        let p = Double(value ?? 0) / 100
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(value == nil ? AnyShapeStyle(.white.opacity(0.15))
                                  : (value ?? 0) >= entry.goal ? AnyShapeStyle(green) : AnyShapeStyle(.white.opacity(0.5)))
                            .frame(height: max(2, 18 * p))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 18, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(.white.opacity(0.6)).frame(height: 1)
                        .offset(y: -18 * Double(entry.goal) / 100)
                }
                Text(L("Goal \(entry.goal)% · last 7 days"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetAccentable()

        default: // circular
            Gauge(value: Double(percent), in: 0...100) {
                Image(systemName: met ? "checkmark" : "target")
            } currentValueLabel: {
                Text(text)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(green)
            .widgetAccentable()
        }
    }
}

// MARK: - Mini graph (circular)

/// The reading with the last 2 hours drawn underneath, for round slots.
struct SparklineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseSparkline", provider: GlucoseProvider()) { entry in
            SparklineView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.history)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose Mini Graph")
        .description("Latest reading with a small 2-hour trace.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct SparklineView: View {
    let entry: GlucoseEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let s = entry.snapshot {
                let stale = s.isStale(at: entry.date)
                let tint: Color = stale ? .gray : s.widgetColor
                let since = s.current.date.addingTimeInterval(-2 * 3600)
                let points = (s.history + [s.current]).filter { $0.date >= since }.sorted { $0.date < $1.date }
                let values = points.map(\.mgdl)
                let lower = min(values.min() ?? s.targetLow, s.targetLow) - 5
                let upper = max(values.max() ?? s.targetHigh, s.targetHigh) + 5
                let signal = SignalCheck.state(s, now: entry.date)
                if !signal.isOK {
                    Circle()
                        .stroke(signal.color.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                        .padding(1)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 1) {
                        if !signal.isOK {
                            TrendOrSignal(snapshot: s, signal: signal, size: 8)
                        }
                        Text(entry.unit.format(s.current.mgdl))
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .minimumScaleFactor(0.6)
                            .strikethrough(stale)
                            .foregroundStyle(tint)
                    }
                    Chart {
                        RuleMark(y: .value("Low", s.targetLow))
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(.white.opacity(0.5))
                        GapLine(points: points, width: 1.5, tint: tint)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .chartXScale(domain: since...s.current.date)
                    .chartYScale(domain: lower...upper)
                    .frame(width: 32, height: 14)
                }
                .widgetAccentable()
            } else {
                Text("--").font(.system(size: 16, weight: .bold, design: .rounded))
            }
        }
    }
}

// MARK: - Forecast ring (circular)

/// The reading in the middle, with an arc from now to where the next half
/// hour is heading, coloured by where it ends up.
struct ForecastRingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseForecastRing", provider: GlucoseProvider()) { entry in
            ForecastRingView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.history)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose Forecast")
        .description("Reading with an arc to where the next 30 minutes are heading.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct ForecastRingView: View {
    let entry: GlucoseEntry

    private let sweep = 0.75
    private func fraction(_ mgdl: Double) -> Double {
        min(max((mgdl - gaugeRange.lowerBound) / (gaugeRange.upperBound - gaugeRange.lowerBound), 0), 1)
    }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let s = entry.snapshot {
                let stale = s.isStale(at: entry.date)
                let signal = SignalCheck.state(s, now: entry.date)
                let tint: Color = stale ? .gray : s.widgetColor
                let now = fraction(s.current.mgdl)
                // A forecast from an old reading would mislead: drop it while late.
                let end = signal.isOK ? entry.forecast.last : nil
                let endFraction = end.map { fraction($0.mgdl) }
                let endColor = end.map {
                    ColorTheme.current.color(GlucoseRange($0.mgdl, low: s.targetLow, high: s.targetHigh))
                } ?? tint
                GeometryReader { geo in
                    let size = min(geo.size.width, geo.size.height)
                    let line: CGFloat = 5
                    let radius = (size - line) / 2
                    ZStack {
                        ZStack {
                            Circle()
                                .trim(from: 0, to: sweep)
                                .stroke(.white.opacity(0.16), style: trackStyle(signal, line: line))
                            Circle()
                                .trim(from: fraction(s.targetLow) * sweep, to: fraction(s.targetHigh) * sweep)
                                .stroke(ColorTheme.current.inRange.opacity(0.3), style: StrokeStyle(lineWidth: line))
                            if let endFraction, !stale {
                                Circle()
                                    .trim(from: min(now, endFraction) * sweep, to: max(now, endFraction) * sweep)
                                    .stroke(endColor, style: StrokeStyle(lineWidth: line, lineCap: .round))
                                    .widgetAccentable()
                            }
                        }
                        .rotationEffect(.degrees(135))
                        // Now: solid dot. Where it's heading: hollow ring.
                        Circle()
                            .fill(.white)
                            .frame(width: 7, height: 7)
                            .offset(x: radius)
                            .rotationEffect(.degrees(135 + now * 270))
                        if let endFraction, !stale {
                            Circle()
                                .strokeBorder(endColor, lineWidth: 2)
                                .background(Circle().fill(.black))
                                .frame(width: 8, height: 8)
                                .offset(x: radius)
                                .rotationEffect(.degrees(135 + endFraction * 270))
                        }
                        VStack(spacing: -2) {
                            Text(entry.unit.format(s.current.mgdl))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .strikethrough(stale)
                                .foregroundStyle(tint)
                                .widgetAccentable()
                            if !signal.isOK {
                                TrendOrSignal(snapshot: s, signal: signal, size: 9)
                            } else if let end, !stale {
                                Text("→\(entry.unit.format(end.mgdl))")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(endColor)
                                    .minimumScaleFactor(0.6)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9)
                    }
                    .frame(width: size, height: size)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Glucose \(entry.unit.format(s.current.mgdl))")
                .accessibilityValue(signal.isOK
                                    ? end.map { L("Heading to about \(entry.unit.format($0.mgdl)) in 30 minutes") } ?? ""
                                    : signal.spoken)
            } else {
                Image(systemName: "drop.fill")
            }
        }
    }
}
