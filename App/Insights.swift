import SwiftUI
import WatchKit
import Charts

// MARK: - Range bands

extension RangeBand {
    var color: Color {
        let theme = ColorTheme.current
        switch self {
        case .veryLow: return theme.veryLow
        case .low: return theme.low
        case .inRange: return theme.inRange
        case .high: return theme.high
        case .veryHigh: return theme.veryHigh
        }
    }
}

// MARK: - Page 3: stats

struct StatsPage: View {
    let snapshot: GlucoseSnapshot
    let timeline: [GlucoseReading]
    let unit: GlucoseUnit
    @State private var period = Period.day
    /// Where each card starts in the scroll content, for gentle snapping.
    @State private var cardTops: [CGFloat] = []
    /// The 90-day archive, for comparing this sensor with the last one.
    @State private var sensorSlots: [GlucoseReading]?
    @State private var a1cSlots: [GlucoseReading]?
    @State private var a1c: A1cSummary?
    @AppStorage(A1cSource.revisionKey, store: AppGroup.defaults) private var a1cRevision = 0

    enum Period: Double, CaseIterable {
        case day = 1, week = 7, twoWeeks = 14
        var label: String { self == .day ? L("\(24)h") : L("\(Int(rawValue))d") }
    }

    var body: some View {
        let since = snapshot.current.date.addingTimeInterval(-period.rawValue * 86_400)
        let readings = timeline.filter { $0.date >= since }
        let stats = GlucoseStats(GlucoseStats.bucketed(readings), low: snapshot.targetLow, high: snapshot.targetHigh)
        let available = timeline.first.map { snapshot.current.date.timeIntervalSince($0.date) / 86_400 } ?? 0

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                RingsCard()
                    .cardTop()
                NavigationLink(destination: RangeCalendarView()) { GoalCard() }
                    .cardTop()
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the time-in-range calendar")
                GoalLadderCard()
                A1cCard(slots: a1cSlots, summary: a1c)
                    .cardTop()
                RangeRunCard()
                    .cardTop()
                LowFreeCard()
                    .cardTop()
                SensorCompareCard(slots: sensorSlots)
                    .cardTop()
                FingerstickCard()
                    .cardTop()
                NavigationLink(destination: LowTreatmentsView()) { LowHistoryCard() }
                    .cardTop()
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens each low treated this week")
                BadgesCard()
                    .cardTop()
                WeatherCard()
                    .cardTop()
                WeekMosaicCard()
                    .cardTop()
                SpiralCard()
                    .cardTop()
                RidgeCard()
                    .cardTop()
                EpisodesCard()
                    .cardTop()
                ClockCard()
                    .cardTop()
                TreatmentsCard()
                    .cardTop()
                SteadinessCard(timeline: timeline)
                    .cardTop()
                NavigationLink(destination: NightSkyView()) { NightCard() }
                    .cardTop()
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens last night on a larger chart")
                NavigationLink(destination: BedtimeCheckView()) {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
                        Text("Bedtime check")
                            .scaledFont(size: 13, weight: .semibold, design: .rounded)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").scaledFont(size: 10, weight: .bold).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .cardSurface(cornerRadius: 14, opacity: 0.08)
                }
                .buttonStyle(.plain)
                .accessibilityHint("How likely a low looks tonight")
                DawnCard()
                    .cardTop()
                PatternsCard()
                    .cardTop()
                HourGridCard(timeline: timeline, low: snapshot.targetLow, high: snapshot.targetHigh)
                    .cardTop()

                HStack(spacing: 4) {
                    ForEach(Period.allCases, id: \.self) { p in
                        Button { withAnimation(.snappy) { period = p } } label: {
                            Text(p.label)
                                .scaledFont(size: 12, weight: .bold, design: .rounded)
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(Capsule().fill(period == p ? GlucoseRange.inRange.color : .white.opacity(0.12)))
                                .foregroundStyle(period == p ? .black : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let stats {
                    // Side by side when the band names fit; otherwise the legend goes below.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            RangeDonut(stats: stats)
                                .frame(width: 70, height: 70)
                            DonutLegend(stats: stats)
                        }
                        VStack(spacing: 6) {
                            RangeDonut(stats: stats)
                                .frame(width: 80, height: 80)
                            BandLegend(stats: stats)
                        }
                    }

                    HStack(spacing: 6) {
                        StatTile(title: L("AVG"), value: unit.format(stats.mean),
                                 tint: RangeBand(stats.mean, low: snapshot.targetLow, high: snapshot.targetHigh).color)
                        StatTile(title: L("GMI"), value: String(format: "%.1f%%", locale: .current, stats.gmi), tint: .white)
                        StatTile(title: L("CV"), value: L("\(Int(stats.cv.rounded()))%"),
                                 tint: stats.cv <= 36 ? GlucoseRange.inRange.color : GlucoseRange.high.color)
                    }

                    Text(footnote(stats, available: available))
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)

                    NavigationLink(destination: WeekRecapView()) {
                        Label("Your week", systemImage: "sparkles")
                            .scaledFont(size: 14, weight: .semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.yellow)

                    NavigationLink(destination: ReportView()) {
                        Label("14-day report", systemImage: "doc.text.fill")
                            .scaledFont(size: 14, weight: .semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(GlucoseRange.inRange.color)

                    NavigationLink(destination: MealResponseView()) {
                        Label("Meal response", systemImage: "fork.knife")
                            .scaledFont(size: 14, weight: .semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.orange)

                    NavigationLink(destination: ExerciseInsightView()) {
                        Label("Exercise effect", systemImage: "figure.run")
                            .scaledFont(size: 14, weight: .semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(.mint)
                } else {
                    Text("Not enough readings yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            .coordinateSpace(name: CardSnap.space)
            .onPreferenceChange(CardTops.self) { cardTops = $0 }
        }
        .scrollTargetBehavior(CardSnap(tops: cardTops))
        .task {
            guard sensorSlots == nil else { return }
            let recent = timeline
            sensorSlots = await Task.detached { HistoryStore.slots(days: HistoryStore.archiveDays, recent: recent) }.value
            await loadA1c()
        }
        .onChange(of: a1cRevision) { Task { await loadA1c() } }
        .pageBackground(GlucoseRange.inRange.color.opacity(0.6))
        .pageTitle(L("Stats"), icon: "chart.bar.fill", color: GlucoseRange.inRange.color)
    }

    private func loadA1c() async {
        let slots = A1cSource.slots(sensorSlots), now = snapshot.current.date
        a1c = await Task.detached { slots.flatMap { A1cSource.summary(slots: $0, now: now) } }.value
        a1cSlots = slots
    }

    private func footnote(_ stats: GlucoseStats, available: Double) -> String {
        var text = L("\(stats.count) × 15-min slots · target \(unit.format(snapshot.targetLow))–\(unit.format(snapshot.targetHigh)). CV ≤ 36% is stable.")
        if available < period.rawValue - 0.5 {
            text += L(" Only \(formatDays(available)) collected so far.")
        }
        if period != .twoWeeks || available < 13 {
            text += L(" GMI needs ~14 days to be meaningful.")
        }
        return text
    }
}

/// Today's time in range against the goal, the last 7 days, and the streak.
struct GoalCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The streak last time the card was seen; a bigger one now gets a celebration.
    @AppStorage("goal.seenStreak") private var seenStreak = 0
    @State private var flare = 0
    @State private var grew = false

    var body: some View {
        let calendar = Calendar.current
        let today = Date.now
        let goal = store.rangeGoal
        let todayResult = store.goalDays[RangeGoal.key(today)]
        let streak = RangeGoal.streak(store.goalDays, goal: goal, today: today)
        let week = (0..<7).reversed().map { calendar.date(byAdding: .day, value: -$0, to: today)! }
        let green = GlucoseRange.inRange.color

        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: Double(todayResult?.percent ?? 0) / 100)
                    .stroke(green.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // Goal marker
                Capsule()
                    .fill(.white)
                    .frame(width: 2, height: 9)
                    .offset(y: -22)
                    .rotationEffect(.degrees(Double(goal) / 100 * 360))
                VStack(spacing: -2) {
                    Text(todayResult.map { "\($0.percent)%" } ?? "–")
                        .scaledFont(size: 14, weight: .heavy, design: .rounded)
                    Text("today").scaledFont(size: 8).foregroundStyle(.secondary)
                }
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(streak > 0 ? AnyShapeStyle(LinearGradient(colors: [.yellow, .orange, .red], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(.secondary))
                        .symbolEffect(.bounce.up, options: .repeat(2), value: flare)
                        .scaleEffect(grew ? 1.35 : 1, anchor: .bottom)
                        .shadow(color: .orange.opacity(grew ? 0.9 : 0), radius: 6)
                    Text(streak == 1 ? "1 day" : "\(streak) days")
                        .scaledFont(size: 15, weight: .bold, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText(value: Double(streak)))
                }
                .playWhenSeen(pageVisible: visible) { celebrate(streak) }
                // Dots shrink on the smallest watches rather than widening
                // the card (fixed 9 pt dots pushed the Stats page off a 40 mm screen).
                HStack(spacing: 2) {
                    ForEach(week, id: \.self) { day in
                        let r = store.goalDays[RangeGoal.key(day)]
                        let enough = (r?.slots ?? 0) >= RangeGoal.minimumSlots
                        let met = enough && (r?.percent ?? 0) >= goal
                        VStack(spacing: 1) {
                            Circle()
                                .fill(met ? green : enough ? .white.opacity(0.35) : .white.opacity(0.1))
                                .frame(minWidth: 5, maxWidth: 9)
                                .aspectRatio(1, contentMode: .fit)
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .scaledFont(size: 7)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        .frame(minWidth: 0, maxWidth: 11)
                    }
                }
                Text("Goal \(goal)% in range")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .combine)
    }
}

func formatDays(_ days: Double) -> String {
    days < 1 ? L("\(Int((days * 24).rounded()))h") : LF("%.1f days", days)
}

struct BandBar: View {
    let stats: GlucoseStats
    /// Grows in from the left on appear, and each time the Stats page comes into view.
    @State private var grown = 0.0
    @Environment(\.statsVisible) private var visible
    /// Outside the Stats page (the report), play as soon as it's seen.
    var inStats = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let bands = RangeBand.allCases.filter { stats.share($0) > 0 }
            let gaps = CGFloat(max(bands.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(bands, id: \.self) { band in
                    Rectangle()
                        .fill(band.color.gradient)
                        .rangePattern(band == .low || band == .veryLow ? .low : band == .high || band == .veryHigh ? .high : nil)
                        .frame(width: max(3, (geo.size.width - gaps) * stats.share(band)))
                }
            }
        }
        .mask(alignment: .leading) {
            GeometryReader { geo in Capsule().frame(width: geo.size.width * grown) }
        }
        .clipShape(Capsule())
        .playWhenSeen(pageVisible: visible || !inStats) { grow() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time in ranges")
        .accessibilityValue(RangeBand.allCases.filter { stats.share($0) > 0 }
            .map { L("\($0.name) \(Int((stats.share($0) * 100).rounded())) percent") }
            .joined(separator: ", "))
    }
}

extension BandBar {
    private func grow() {
        guard !reduceMotion else { grown = 1; return }
        grown = 0
        withAnimation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.1)) { grown = 1 }
    }
}

struct BandLegend: View {
    let stats: GlucoseStats

    var body: some View {
        let columns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(RangeBand.allCases.filter { $0 != .inRange }, id: \.self) { band in
                HStack(spacing: 3) {
                    Circle().fill(band.color).frame(width: 5, height: 5)
                    Text("\(band.name) \(percent(stats.share(band)))")
                }
                .scaledFont(size: 10, weight: .medium)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func percent(_ share: Double) -> String {
        share > 0 && share < 0.01 ? L("<1%") : L("\(Int((share * 100).rounded()))%")
    }
}

// MARK: - Page 4: daily pattern (AGP)

/// The last 14 days folded onto one day, like the AGP report: median line with
/// the 25–75% and 5–95% ranges, from 15-minute slots. Tap to read a time of
/// day; the Crown then moves through it.
struct PatternPage: View {
    let snapshot: GlucoseSnapshot
    let timeline: [GlucoseReading]
    let events: [LoggedEvent]
    let unit: GlucoseUnit
    @State private var selected: AGPBin?
    @State private var crown = 0.0
    @FocusState private var crownFocused: Bool
    /// 0 → 1 as the chart draws in on each visit.
    @State private var reveal: CGFloat = 0

    var body: some View {
        let since = snapshot.current.date.addingTimeInterval(-AGP.days * 86_400)
        let slots = GlucoseStats.bucketed(timeline.filter { $0.date >= since })
        let bins = AGP.bins(slots, low: snapshot.targetLow, high: snapshot.targetHigh)
        let days = slots.first.map { snapshot.current.date.timeIntervalSince($0.date) / 86_400 } ?? 0
        let low = unit.convert(snapshot.targetLow)
        let high = unit.convert(snapshot.targetHigh)
        let tint = Color(red: 0.45, green: 0.62, blue: 1.0)
        let pad = unit == .mgdl ? 15.0 : 0.8
        let floor = min(unit.convert(bins.map(\.p5).min() ?? snapshot.targetLow), low) - pad
        let ceiling = max(unit.convert(bins.map(\.p95).max() ?? snapshot.targetHigh), high) + pad

        VStack(alignment: .leading, spacing: 4) {
            Chart {
                RectangleMark(yStart: .value("Low", low), yEnd: .value("High", high))
                    .foregroundStyle(GlucoseRange.inRange.color.opacity(0.10))
                ForEach(bins) { bin in
                    AreaMark(x: .value("Hour", bin.hour),
                             yStart: .value("P5", unit.convert(bin.p5)),
                             yEnd: .value("P95", unit.convert(bin.p95)),
                             series: .value("Band", "outer"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(tint.opacity(0.18 * reveal))
                    AreaMark(x: .value("Hour", bin.hour),
                             yStart: .value("P25", unit.convert(bin.p25)),
                             yEnd: .value("P75", unit.convert(bin.p75)),
                             series: .value("Band", "inner"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(tint.opacity(0.38 * reveal))
                    LineMark(x: .value("Hour", bin.hour), y: .value("Median", unit.convert(bin.p50)))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(.white)
                }
                RuleMark(y: .value("Low", low))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(GlucoseRange.low.color.opacity(0.6))
                RuleMark(y: .value("High", high))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(GlucoseRange.high.color.opacity(0.6))
                // When meals, insulin and exercise usually happen, as ticks along the bottom.
                ForEach(events.filter { $0.kind != .note && $0.date >= since }) { event in
                    PointMark(x: .value("Hour", hourOfDay(event.date)), y: .value("Event", floor + pad * 0.3))
                        .symbol(.circle)
                        .symbolSize(18)
                        .foregroundStyle(event.kind.color.opacity(0.8))
                }
                if let selected {
                    RuleMark(x: .value("Hour", selected.hour))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(.white.opacity(0.7))
                    PointMark(x: .value("Hour", selected.hour), y: .value("Median", unit.convert(selected.p50)))
                        .symbolSize(40)
                        .foregroundStyle(.white)
                }
            }
            .chartXScale(domain: 0...24)
            .chartYScale(domain: floor...ceiling)
            .chartPlotStyle { $0.drawIn(reveal) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Daily pattern, \(Int(days.rounded())) days")
            .accessibilityValue(Spoken.pattern(bins, unit: unit))
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel {
                        if let h = value.as(Int.self) { Text(h == 24 ? "" : "\(h)") }
                    }
                    .font(.system(size: 9))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel().font(.system(size: 9))
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture().onEnded { tap in
                                guard let plot = proxy.plotFrame else { return }
                                let x = tap.location.x - geo[plot].origin.x
                                guard let hour: Double = proxy.value(atX: x),
                                      let nearest = bins.min(by: { abs($0.hour - hour) < abs($1.hour - hour) }),
                                      nearest != selected else {
                                    withAnimation(.snappy) { selected = nil }
                                    crownFocused = false
                                    return
                                }
                                withAnimation(.snappy) { selected = nearest }
                                crown = Double(bins.firstIndex(of: nearest) ?? 0)
                                crownFocused = true
                            }
                        )
                }
            }
            .focusable(selected != nil)
            .focused($crownFocused)
            .focusEffectDisabled()
            .digitalCrownRotation(
                $crown,
                from: 0,
                through: Double(max(bins.count - 1, 0)),
                by: 1,
                sensitivity: .low,
                isContinuous: true,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: crown) { _, value in
                guard selected != nil, !bins.isEmpty else { return }
                let index = ((Int(value.rounded()) % bins.count) + bins.count) % bins.count
                if bins[index] != selected { withAnimation(.snappy) { selected = bins[index] } }
            }

            Group {
                if let selected {
                    Text(detail(selected))
                } else {
                    Text(insight(bins, days: days))
                }
            }
            .scaledFont(size: 11, weight: .medium)
            .foregroundStyle(.secondary)
            .lineLimit(RingsCard.narrow ? 3 : 2) // the chart gives way on 40–41 mm
            .minimumScaleFactor(0.8)

            // After travel each reading sits at the local time where it was taken.
            let zones = TimeZoneLog.zoneCount(in: DateInterval(start: since, end: snapshot.current.date))
            if zones > 1 {
                Label("\(zones) time zones · local times", systemImage: "airplane")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel("Readings from \(zones) time zones, each at its local time")
            }
        }
        .padding(.horizontal, 4)
        .pageBackground(tint)
        .pageTitle(L("Pattern"), icon: "clock.fill", color: tint)
        .modifier(DrawInTrigger(progress: $reveal))
    }

    private func hourOfDay(_ date: Date) -> Double {
        let c = Calendar.current.localClock(date)
        return Double(c.hour) + Double(c.minute) / 60
    }

    /// "03:00" for the half-hour a bin covers.
    private func clock(_ bin: AGPBin) -> String {
        let start = Int(((bin.hour - 0.25) * 60).rounded())
        return String(format: "%02d:%02d", start / 60, start % 60)
    }

    private func detail(_ bin: AGPBin) -> String {
        var text = L("\(clock(bin)) · typical \(unit.format(bin.p50)), middle half \(unit.format(bin.p25))–\(unit.format(bin.p75))")
        if bin.lowShare >= 0.05 { text += L(" · \(Int((bin.lowShare * 100).rounded()))% low") }
        else if bin.highShare >= 0.05 { text += L(" · \(Int((bin.highShare * 100).rounded()))% high") }
        return text
    }

    private func insight(_ bins: [AGPBin], days: Double) -> String {
        guard days >= 2 else {
            return L("Collecting data: \(formatDays(days)) so far. Patterns get clearer after a few days.")
        }
        if let worstLow = bins.max(by: { $0.lowShare < $1.lowShare }), worstLow.lowShare >= 0.1 {
            return L("Lows most often around \(clock(worstLow)) (\(Int((worstLow.lowShare * 100).rounded()))% of the time). Tap to read any time.")
        }
        if let worstHigh = bins.max(by: { $0.highShare < $1.highShare }), worstHigh.highShare >= 0.25 {
            return L("Highs most often around \(clock(worstHigh)) (\(Int((worstHigh.highShare * 100).rounded()))% of the time). Tap to read any time.")
        }
        return L("No strong low or high pattern over \(formatDays(days)). Tap to read any time.")
    }
}

extension GoalCard {
    /// Flame bounces and grows once when the streak is longer than last time you looked.
    fileprivate func celebrate(_ streak: Int) {
        defer { seenStreak = streak }
        guard streak > seenStreak, streak > 0, !reduceMotion else { return }
        flare += 1
        withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { grew = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.9))
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { grew = false }
        }
        WKInterfaceDevice.current().play(.success)
    }
}

// MARK: - Gentle card snapping

/// Card top edges, in the scroll content's coordinates.
struct CardTops: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) { value += nextValue() }
}

extension View {
    /// Reports this card's top edge, so a scroll can settle on it, and gives it
    /// a little depth as it moves past the screen edges.
    func cardTop() -> some View {
        modifier(CardDepth()).background(GeometryReader { geo in
            Color.clear.preference(key: CardTops.self, value: [geo.frame(in: .named(CardSnap.space)).minY])
        })
    }
}

/// Settles a scroll on a card's top edge, but only when it would stop close to
/// one: a card taller than the screen can still be read all the way through.
struct CardSnap: ScrollTargetBehavior {
    static let space = "cardSnap"
    let tops: [CGFloat]
    /// How far from a card's edge a scroll still snaps to it.
    var reach: CGFloat = 36

    /// Slower than this (points per millisecond) is a drag or a crown turn, which stays where it stops.
    var minSpeed: CGFloat = 0.5

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let speed = context.velocity.dy
        guard abs(speed) >= minSpeed else { return }
        // Leave the first and last screens alone, so a scroll always reaches
        // its end and the next swipe goes on to the next page.
        let y = target.rect.minY
        let end = context.contentSize.height - context.containerSize.height
        guard y > 0, y < end - context.containerSize.height else { return }
        // Only settle ahead of the fling: snapping back to the card just left
        // would undo short scrolls and trap the scroll above the next page.
        let ahead = tops.map { max(0, $0 - 6) }   // the gap above a card stays visible
            .filter { speed > 0 ? $0 >= y : $0 <= y }
        guard let nearest = ahead.min(by: { abs($0 - y) < abs($1 - y) }),
              abs(nearest - y) <= reach, nearest <= end else { return }
        target.rect.origin.y = nearest
    }
}

// MARK: - Goal ladder

/// Offers to move the daily goal after two strong weeks, or a rough stretch.
struct GoalLadderCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var hidden = false

    var body: some View {
        if !hidden, let s = suggestion {
            let raise = s.direction == .raise
            let tint: Color = raise ? GlucoseRange.inRange.color : .teal
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: raise ? "arrow.up.forward.circle.fill" : "arrow.down.forward.circle.fill")
                        .foregroundStyle(tint)
                    Text(s.title)
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(s.from)% → \(s.to)%")
                        .scaledFont(size: 10, weight: .bold, design: .rounded)
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                Text(s.text)
                    .scaledFont(size: 11)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.snappy) {
                            store.rangeGoal = s.to
                            hidden = true
                        }
                        WKInterfaceDevice.current().play(.success)
                    } label: {
                        Text("Set \(s.to)%")
                            .scaledFont(size: 12, weight: .bold, design: .rounded)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(tint)
                    Button {
                        GoalLadder.dismiss()
                        withAnimation(.snappy) { hidden = true }
                    } label: {
                        Text("Not now")
                            .scaledFont(size: 12, weight: .semibold)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .cardSurface()
            .transition(.opacity.combined(with: .scale(scale: 0.95)))
        }
    }

    private var suggestion: GoalLadder.Suggestion? {
        #if DEBUG
        if let demo = ProcessInfo.processInfo.environment["LADDER_DEMO"] {
            return demo == "ease"
                ? GoalLadder.Suggestion(direction: .ease, from: 70, to: 65, met: 3, days: 13, typical: 61, streakAtNew: 1)
                : GoalLadder.Suggestion(direction: .raise, from: 70, to: 75, met: 13, days: 14, typical: 81, streakAtNew: 9)
        }
        #endif
        return GoalLadder.current(days: store.goalDays, goal: store.rangeGoal)
    }
}
