import SwiftUI
import Charts
import WatchKit

// MARK: - Night look

extension EnvironmentValues {
    /// True during the night hours with Night look on: pages turn dim deep red.
    @Entry var nightLook = false
    /// Night look's red-only option is showing.
    @Entry var nightRedOnly = false
}

private struct PageBackground: ViewModifier {
    let color: Color
    let placement: ContainerBackgroundPlacement
    @Environment(\.nightLook) private var night

    func body(content: Content) -> some View {
        content
            .containerBackground(for: placement) {
                if night { nightGradient } else { AppBackground(glow: color) }
            }
            // Dimmer foreground. No colour tint: it would shift the range
            // colours (the Clear palette's yellow toward orange).
            .brightness(night ? -0.12 : 0)
    }

    private var nightGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 0.30, green: 0.02, blue: 0.05),
                                Color(red: 0.10, green: 0.0, blue: 0.02), .black],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension View {
    /// The page's tinted gradient, or the night look during the night hours.
    func pageBackground(_ color: Color, for placement: ContainerBackgroundPlacement = .tabView) -> some View {
        modifier(PageBackground(color: color, placement: placement))
    }
}

// MARK: - Urgent low

/// Takes over the main page below 55 mg/dL until the low is treated: nothing
/// else on the page matters then.
struct UrgentLowHero: View {
    let snapshot: GlucoseSnapshot
    let unit: GlucoseUnit
    let deltaText: String
    @EnvironmentObject private var store: GlucoseStore
    @State private var working = false

    static func shows(_ snapshot: GlucoseSnapshot, treated: Bool, now: Date) -> Bool {
        !treated && !snapshot.isStale(at: now) && snapshot.current.mgdl < AlertManager.urgentLowMgdl
    }

    private let red = Color(red: 1.0, green: 0.18, blue: 0.22)

    var body: some View {
        VStack(spacing: 2) {
            Label("URGENT LOW", systemImage: "exclamationmark.triangle.fill")
                .scaledFont(size: 13, weight: .black, design: .rounded)
                .foregroundStyle(.white)

            HStack(alignment: .center, spacing: 4) {
                Text(unit.format(snapshot.current.mgdl))
                    .font(.system(size: 76, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: snapshot.current.mgdl))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 30, weight: .black))
                    .rotationEffect(snapshot.current.trend.angle)
            }
            .foregroundStyle(.white)

            Text("\(deltaText) · treat now, check with a meter")
                .scaledFont(size: 11, weight: .semibold, design: .rounded)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)

            Spacer(minLength: 4)

            Button {
                working = true
                Task {
                    await store.treatLow()
                    working = false
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "cube.fill")
                    Text("Treated · \(Int(store.treatmentCarbs)) g")
                }
                .scaledFont(size: 17, weight: .heavy, design: .rounded)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(.white))
                .foregroundStyle(red)
            }
            .buttonStyle(.plain)
            .disabled(working)
            .accessibilityHint("Logs \(Int(store.treatmentCarbs)) grams of fast carbs and reminds you to recheck in \(store.recheckMinutes) minutes")
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .containerBackground(for: .tabView) {
            PulsingRed(red: red)
        }
    }
}

/// Slow breathing red, so the page reads as an alarm from across the room.
private struct PulsingRed: View {
    let red: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            red.opacity(0.85)
        } else {
            red.phaseAnimator([0.65, 0.95]) { color, phase in
                color.opacity(phase)
            } animation: { _ in .easeInOut(duration: 1.2) }
        }
    }
}

// MARK: - Time-in-range calendar

/// One square per day, coloured by time in range; tap a day for its curve.
struct RangeCalendarView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var weeks = 4
    @State private var slots: [GlucoseReading] = []
    @State private var selected: Date?

    private let calendar = Calendar.current

    var body: some View {
        let low = store.snapshot?.targetLow ?? 70
        let high = store.snapshot?.targetHigh ?? 180
        let goal = store.rangeGoal
        let results = dayResults(low: low, high: high)
        let days = gridDays()

        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let selected {
                    VStack(spacing: 4) {
                        DayCurve(day: selected, slots: slots, result: results[RangeGoal.key(selected)],
                                 low: low, high: high, unit: store.unit)
                        if DayReplay.frames(store.timeline, day: selected).count >= 2
                            || DayReplay.frames(slots, day: selected).count >= 2 {
                            NavigationLink(destination: DayReplayView(day: selected, archive: slots)) {
                                Label("Replay day", systemImage: "play.fill")
                                    .scaledFont(size: 12, weight: .semibold)
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(Capsule().fill(GlucoseRange.inRange.color.opacity(0.25)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .transition(.opacity)
                } else {
                    let counted = days.compactMap { results[RangeGoal.key($0)] }.filter { $0.slots >= RangeGoal.minimumSlots }
                    let met = counted.filter { $0.percent >= goal }.count
                    Text(counted.isEmpty ? "No full days yet" : "\(met) of \(counted.count) days met \(goal)%")
                        .scaledFont(size: 13, weight: .semibold, design: .rounded)
                    Text("Tap a day to see its curve.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                }

                // Weekday initials in the calendar's own order.
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7])
                            .scaledFont(size: 8, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                    ForEach(days, id: \.self) { day in
                        cell(day, result: results[RangeGoal.key(day)], goal: goal)
                    }
                }

                HStack(spacing: 4) {
                    ForEach([4, 8, 12], id: \.self) { w in
                        Button { withAnimation(.snappy) { weeks = w; selected = nil } } label: {
                            Text("\(w)w")
                                .scaledFont(size: 12, weight: .bold, design: .rounded)
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(Capsule().fill(weeks == w ? GlucoseRange.inRange.color : .white.opacity(0.12)))
                                .foregroundStyle(weeks == w ? .black : .white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Legend(goal: goal)
            }
            .padding(.horizontal, 4)
        }
        .task { slots = HistoryStore.slots(days: HistoryStore.archiveDays, recent: store.history) }
        .pageBackground(GlucoseRange.inRange.color.opacity(0.5), for: .navigation)
        .navigationTitle("Calendar")
    }

    @ViewBuilder
    private func cell(_ day: Date, result: DayResult?, goal: Int) -> some View {
        let today = calendar.isDateInToday(day)
        let future = day > .now
        let isSelected = selected.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        Button {
            withAnimation(.snappy) { selected = isSelected ? nil : day }
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(future ? Color.clear : Self.color(result, goal: goal))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isSelected ? .white : today ? .white.opacity(0.6) : .clear,
                                      lineWidth: isSelected ? 2 : 1)
                }
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(result.map { L("\($0.percent)% in range") + ($0.slots < RangeGoal.minimumSlots ? L(", partial day") : "") } ?? L("No data"))
    }

    /// Met the goal: full green. Within 15 points: half. Further off: amber.
    /// Days with too little data are faint, whatever their percentage.
    static func color(_ result: DayResult?, goal: Int) -> Color {
        guard let result, result.slots > 0 else { return .white.opacity(0.07) }
        guard result.slots >= RangeGoal.minimumSlots else { return .white.opacity(0.2) }
        if result.percent >= goal { return GlucoseRange.inRange.color }
        if result.percent >= goal - 15 { return GlucoseRange.inRange.color.opacity(0.45) }
        return GlucoseRange.high.color.opacity(0.6)
    }

    /// Whole weeks ending with the current one, so columns line up by weekday.
    private func gridDays() -> [Date] {
        let today = calendar.startOfDay(for: .now)
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let first = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: weekStart) else { return [] }
        return (0..<(weeks * 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// From the 90-day archive, topped up with stored results for older days.
    private func dayResults(low: Double, high: Double) -> [String: DayResult] {
        var results = store.goalDays
        for (key, r) in RangeGoal.days(slots, low: low, high: high) where r.slots >= (results[key]?.slots ?? 0) {
            results[key] = r
        }
        return results
    }

    private struct Legend: View {
        let goal: Int
        var body: some View {
            HStack(spacing: 8) {
                item(GlucoseRange.inRange.color, L("≥\(goal)%"))
                item(GlucoseRange.inRange.color.opacity(0.45), L("close"))
                item(GlucoseRange.high.color.opacity(0.6), L("off"))
            }
            .scaledFont(size: 9)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }

        private func item(_ color: Color, _ text: String) -> some View {
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text(text)
            }
        }
    }
}

/// One day's 15-minute curve against the range.
private struct DayCurve: View {
    let day: Date
    let slots: [GlucoseReading]
    let result: DayResult?
    let low: Double
    let high: Double
    let unit: GlucoseUnit

    var body: some View {
        let start = Calendar.current.startOfDay(for: day)
        let end = start.addingTimeInterval(86_400)
        let points = slots.filter { $0.date >= start && $0.date < end }
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .scaledFont(size: 12, weight: .semibold)
                Spacer()
                if let result {
                    Text("\(result.percent)%")
                        .scaledFont(size: 14, weight: .heavy, design: .rounded)
                        .foregroundStyle(GlucoseRange.inRange.color)
                }
            }
            if points.isEmpty {
                Text("No readings that day.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .frame(height: 60)
            } else {
                Chart {
                    RectangleMark(yStart: .value("Low", unit.convert(low)), yEnd: .value("High", unit.convert(high)))
                        .foregroundStyle(GlucoseRange.inRange.color.opacity(0.12))
                    ForEach(points, id: \.date) { r in
                        LineMark(x: .value("Time", r.date), y: .value("Glucose", unit.convert(r.mgdl)))
                            .interpolationMethod(.catmullRom)
                            .foregroundStyle(.white)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: unit.convert(40)...unit.convert(max(300, points.map(\.mgdl).max() ?? 0)))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel(format: .dateTime.hour()).font(.system(size: 8))
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 70)
                .accessibilityElement(children: .ignore)
                .accessibilityChartDescriptor(GlucoseAudioGraph(title: L("Glucose that day"), points: points, unit: unit,
                                                                low: low, high: high))
                .accessibilityLabel("Glucose that day")
                .accessibilityValue(Spoken.chart(points, hours: 24, unit: unit, low: low, high: high))
            }
        }
    }
}

// MARK: - Daily rings

extension EnvironmentValues {
    /// True while the Stats page is the one on screen (pages next to it are preloaded).
    @Entry var statsVisible = false
    /// True while this page of the dashboard is the one on screen.
    @Entry var pageVisible = false
}

/// Range, low-free and steady rings for today; a small burst when all three close.
struct RingsCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst = 0

    static let lowFreeColor = Color(red: 0.25, green: 0.78, blue: 1.0)
    static let steadyColor = Color(red: 0.72, green: 0.48, blue: 1.0)

    var body: some View {
        let low = store.snapshot?.targetLow ?? 70
        let high = store.snapshot?.targetHigh ?? 180
        let goal = store.rangeGoal
        // Likely pressure lows from last night don't open the low ring.
        let today = store.timeline.filter { $0.date >= Calendar.current.startOfDay(for: .now).addingTimeInterval(-3600) }
        let pressure = PressureLow.episodes(today, low: low, events: store.events)
            .filter { Calendar.current.isDateInToday($0.start) }
        let rings = Self.rings(PressureLow.removing(pressure, from: store.timeline), low: low, high: high, goal: goal)
        let rangeTarget = Double(goal) / 100 * 96
        // Smaller rings on 40–41 mm screens, so the labels keep their words.
        let box: CGFloat = Self.narrow ? 46 : 56

        HStack(spacing: Self.narrow ? 6 : 10) {
            ZStack {
                ring(rings.range, color: GlucoseRange.inRange.color, size: 54)
                // A low today stops the middle ring just short of closing.
                ring(rings.hadLow ? min(rings.lowFree, 0.96) : rings.lowFree, color: Self.lowFreeColor, size: 38)
                ring(rings.steady, color: Self.steadyColor, size: 22)
                // Always in the tree, so its animation sees the trigger change.
                Burst(trigger: burst)
                    .opacity(reduceMotion ? 0 : 1)
            }
            .frame(width: 56, height: 56)
            .scaleEffect(box / 56)
            .frame(width: box, height: box)
            .keyframeAnimator(initialValue: 1.0, trigger: burst) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(1.15, duration: 0.25)
                SpringKeyframe(1.0, duration: 0.5)
            }

            VStack(alignment: .leading, spacing: 2) {
                row(L("Range"), hours: DailyRings.hours(rings.range, target: rangeTarget),
                    closed: rings.range >= 1, color: GlucoseRange.inRange.color)
                if rings.hadLow {
                    HStack(spacing: 4) {
                        Circle().fill(Self.lowFreeColor).frame(width: 6, height: 6)
                        Text(rings.lowDips > 1 ? "\(rings.lowDips) lows" : "Low today")
                            .scaledFont(size: 10, weight: .semibold).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(GlucoseRange.low.color)
                        Spacer(minLength: 2)
                        // How long below the low, so the row has a number like the others.
                        Text(DailyRings.minutesText(rings.lowSlots * 15))
                            .scaledFont(size: 11, weight: .bold, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(GlucoseRange.low.color)
                            .fixedSize()
                            .layoutPriority(1)
                    }
                } else {
                    row(L("No lows"), hours: DailyRings.hours(rings.lowFree, target: Double(DailyRings.lowFreeTarget)),
                        closed: rings.lowFreeClosed, color: Self.lowFreeColor)
                }
                if !pressure.isEmpty {
                    Label(pressure.count == 1 ? "1 pressure low left out" : "\(pressure.count) pressure lows left out",
                          systemImage: "bed.double.fill")
                        .scaledFont(size: 8)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                row(L("Steady"), hours: DailyRings.hours(rings.steady, target: Double(DailyRings.steadyTarget)),
                    closed: rings.steady >= 1, color: Self.steadyColor)
                Text(rings.allClosed ? "All closed today" : "Hours today")
                    .scaledFont(size: 9, weight: rings.allClosed ? .bold : .regular)
                    .foregroundStyle(rings.allClosed ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today's rings")
        .accessibilityValue(spoken(rings, rangeTarget: rangeTarget)
                            + (pressure.isEmpty ? "" : ". " + plural(pressure.count, "1 likely pressure low left out", "\(pressure.count) likely pressure lows left out")))
        .task(id: Pair(rings: rings, visible: visible)) {
            // Only while on screen: the flag is spent once a day.
            guard visible, DailyRings.shouldCelebrate(rings) else { return }
            WKInterfaceDevice.current().play(.success)
            burst += 1
        }
    }

    private struct Pair: Equatable { let rings: DailyRings; let visible: Bool }

    static func rings(_ timeline: [GlucoseReading], low: Double, high: Double, goal: Int) -> DailyRings {
        #if DEBUG
        // RINGS_DEMO=1 shows all three closed, to see the celebration.
        if ProcessInfo.processInfo.environment["RINGS_DEMO"] == "1" {
            return DailyRings(range: 1.1, lowFree: 1, steady: 1.05)
        }
        #endif
        return DailyRings.today(timeline, low: low, high: high, goal: goal)
    }

    private func ring(_ progress: Double, color: Color, size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 6)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.9), value: progress)
        }
        .frame(width: size, height: size)
    }

    private func row(_ title: String, hours: Double, closed: Bool, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title).scaledFont(size: 10, weight: .medium).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 2)
            if closed || !Self.narrow {
                Image(systemName: "checkmark")
                    .scaledFont(size: 8, weight: .black)
                    .foregroundStyle(color)
                    .opacity(closed ? 1 : 0)
            }
            Text(Self.hoursText(hours))
                .scaledFont(size: 11, weight: .bold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(closed ? color : .white)
                .fixedSize()
                .layoutPriority(1)
        }
    }

    /// 40–41 mm watches (162–176 pt wide).
    static let narrow = WKInterfaceDevice.current().screenBounds.width < 180

    static func hoursText(_ h: Double) -> String {
        h < 10 ? LF("%.1fh", h) : L("\(Int(h.rounded()))h")
    }

    private func spoken(_ r: DailyRings, rangeTarget: Double) -> String {
        func h(_ v: Double) -> String { LF("%.1f hours", v) }
        var parts = [L("\(h(DailyRings.hours(r.range, target: rangeTarget))) in range of \(h(rangeTarget / 4))")]
        parts.append(r.hadLow ? r.lowDips > 1 ? L("\(r.lowDips) lows today, \(r.lowSlots * 15) minutes below") : L("a low today, \(r.lowSlots * 15) minutes below") : L("\(h(DailyRings.hours(r.lowFree, target: Double(DailyRings.lowFreeTarget)))) low-free"))
        parts.append(L("\(h(DailyRings.hours(r.steady, target: Double(DailyRings.steadyTarget)))) steady"))
        if r.allClosed { parts.append(L("all closed")) }
        return parts.joined(separator: ", ")
    }
}

/// Dots flying out from the rings' centre, once per trigger.
private struct Burst: View {
    let trigger: Int
    private let colors: [Color] = [GlucoseRange.inRange.color, RingsCard.lowFreeColor, RingsCard.steadyColor, .yellow]

    var body: some View {
        ZStack {
            ForEach(0..<14, id: \.self) { i in
                let angle = Double(i) / 14 * 2 * .pi
                Circle()
                    .fill(colors[i % colors.count])
                    .frame(width: 4, height: 4)
                    .keyframeAnimator(initialValue: BurstFrame(), trigger: trigger) { dot, f in
                        dot.offset(x: cos(angle) * f.distance, y: sin(angle) * f.distance)
                            .opacity(f.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.distance) {
                            CubicKeyframe(0, duration: 0.01)
                            CubicKeyframe(40, duration: 0.7)
                        }
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(1, duration: 0.01)
                            LinearKeyframe(1, duration: 0.4)
                            LinearKeyframe(0, duration: 0.4)
                        }
                    }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct BurstFrame {
    var distance = 0.0
    var opacity = 0.0
}

// MARK: - On-board bars

/// Insulin and carbs still acting, as two bars that drain from what was
/// logged down to nothing. Used when the row under the dial is free.
struct OnBoardBars: View {
    let insulin: Double
    let carbs: Double
    let now: Date
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let dosed = OnBoard.active(.insulin, store.events, at: now, durationHours: store.insulinHours)
        let eaten = OnBoard.active(.meal, store.events, at: now, durationHours: store.carbHours)
        HStack(spacing: 8) {
            if insulin >= 0.05 {
                bar(icon: "syringe.fill", text: LF("%.1f U", insulin),
                    fraction: dosed > 0 ? insulin / dosed : 0, color: LoggedEvent.Kind.insulin.color)
            }
            if carbs >= 1 {
                bar(icon: "fork.knife", text: "\(Int(carbs.rounded())) g",
                    fraction: eaten > 0 ? carbs / eaten : 0, color: LoggedEvent.Kind.meal.color)
            }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func bar(icon: String, text: String, fraction: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Image(systemName: icon)
                Text(text).monospacedDigit()
            }
            .scaledFont(size: 10, weight: .semibold, design: .rounded)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.2))
                    Capsule().fill(color)
                        .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
                        .animation(.smooth(duration: 1), value: fraction)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
    }

    private var spoken: String {
        var parts: [String] = []
        if insulin >= 0.05 { parts.append(LF("%.1f units of insulin", insulin)) }
        if carbs >= 1 { parts.append(L("\(Int(carbs.rounded())) grams of carbs")) }
        return parts.joined(separator: L(" and ")) + L(" on board")
    }
}

// MARK: - Sensor life

/// Ring that empties over the sensor's life: amber on the last day, red once
/// it has ended, yellow (filling) while warming up.
struct SensorLifeRing: View {
    let sensor: SensorInfo
    let now: Date
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2.5

    var body: some View {
        let (fraction, color) = state
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Sensor")
        .accessibilityValue(spoken)
    }

    private var state: (Double, Color) {
        switch sensor.status(at: now) {
        case .warmingUp(let left):
            return (1 - left / (Double(sensor.warmupMinutes) * 60), .yellow)
        case .active(let left):
            return (left / (Double(sensor.lifetimeDays) * 86_400), SensorLife.color(.active(remaining: left)))
        case .expired:
            return (0, .red)
        }
    }

    private var spoken: String {
        switch sensor.status(at: now) {
        case .warmingUp(let left): return L("warming up, \(SensorInfo.format(left)) left")
        case .active(let left): return L("ends in \(SensorInfo.format(left))")
        case .expired: return L("ended")
        }
    }
}

// MARK: - Weekly recap

/// A number that counts up from zero when it appears.
struct CountingText: View, Animatable {
    var value: Double
    var format: (Double) -> String
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View { Text(format(value)).monospacedDigit() }
}

/// Swipeable cards about the last 7 days, against the 7 before.
struct WeekRecapView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var recap: WeekRecap?
    @State private var loaded = false

    var body: some View {
        Group {
            if let recap {
                TabView {
                    if recap.days.count >= 2 {
                        WeekDaysCard(days: recap.days, goal: store.rangeGoal)
                    }
                    RecapCard(icon: "target", color: GlucoseRange.inRange.color, title: L("In range this week"),
                              value: Double(recap.inRange), format: { L("\(Int($0))%") },
                              detail: change(recap.inRange, recap.previousInRange) { L("\($0) points vs the week before") })
                    if let best = recap.best {
                        RecapCard(icon: "star.fill", color: .yellow, title: L("Best day"),
                                  value: Double(best.percent), format: { L("\(Int($0))%") },
                                  detail: best.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    }
                    RecapCard(icon: "shield.fill", color: RingsCard.lowFreeColor, title: L("Longest without a low"),
                              value: recap.longestLowFree / 3600, format: { RingsCard.hoursText($0) },
                              detail: recap.longestLowFree >= 86_400
                                ? LF("%.1f days in a row", recap.longestLowFree / 86_400) : L("in a row"))
                    RecapCard(icon: "arrow.down.circle.fill", color: GlucoseRange.low.color, title: L("Lows"),
                              value: Double(recap.lows), format: { "\(Int($0))" },
                              detail: change(recap.lows, recap.previousLows) { L("\($0) lows vs the week before") })
                    if streak > 0 {
                        RecapCard(icon: "flame.fill", color: .orange, title: L("Goal streak"),
                                  value: Double(streak), format: { "\(Int($0))" },
                                  detail: plural(streak, "day at \(store.rangeGoal)% or more in range", "days in a row at \(store.rangeGoal)% or more in range"))
                    }
                }
                .tabViewStyle(.verticalPage)
            } else if loaded {
                Text("Needs at least 12 hours of readings this week.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Your week")
        .task {
            let slots = HistoryStore.slots(days: 14, recent: store.history)
            if let s = store.snapshot { recap = WeekRecap(slots, low: s.targetLow, high: s.targetHigh) }
            loaded = true
        }
    }

    private var streak: Int { RangeGoal.streak(store.goalDays, goal: store.rangeGoal, today: .now) }

    private func change(_ now: Int, _ before: Int?, text: (String) -> String) -> String {
        guard let before else { return L("No week before to compare") }
        let d = now - before
        if d == 0 { return L("Same as the week before") }
        return text("\(d > 0 ? "+" : "−")\(abs(d))")
    }
}

/// The week at a glance: time in range per day against the goal.
private struct WeekDaysCard: View {
    let days: [WeekRecap.Day]
    let goal: Int

    var body: some View {
        let met = days.filter { $0.percent >= goal }.count
        let best = days.map(\.percent).max()
        VStack(alignment: .leading, spacing: 6) {
            Text("\(met) of \(days.count) days met \(goal)%")
                .scaledFont(size: 15, weight: .bold, design: .rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days, id: \.date) { day in
                    let color = day.percent >= goal ? GlucoseRange.inRange.color : .gray
                    VStack(spacing: 2) {
                        Text("\(day.percent)")
                            .scaledFont(size: 10, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(day.percent == best ? .yellow : .white)
                        GeometryReader { geo in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(color.gradient)
                                    .frame(height: max(4, geo.size.height * Double(day.percent) / 100))
                            }
                        }
                        Text(day.date, format: .dateTime.weekday(.narrow))
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(met) of \(days.count) days met \(goal) percent")
        .accessibilityValue(days.map { L("\($0.date.formatted(.dateTime.weekday(.wide))) \($0.percent) percent") }.joined(separator: ", "))
        .pageBackground(GlucoseRange.inRange.color.opacity(0.5))
    }
}

private struct RecapCard: View {
    let icon: String
    let color: Color
    let title: String
    let value: Double
    let format: (Double) -> String
    let detail: String
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(color)
            Text(title)
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.secondary)
            CountingText(value: shown, format: format)
                .font(.system(size: 48, weight: .heavy, design: .rounded))
                .foregroundStyle(color.gradient)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(detail)
                .scaledFont(size: 12)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(format(value)), \(detail)")
        .pageBackground(color.opacity(0.7))
        .onAppear {
            if reduceMotion { shown = value; return }
            shown = 0
            withAnimation(.easeOut(duration: 1.1)) { shown = value }
        }
    }
}

// MARK: - Day × hour grid

/// The last 7 days (rows, today at the bottom) by hour of day (columns),
/// each square coloured by that hour's average.
struct HourGridCard: View {
    let timeline: [GlucoseReading]
    let low: Double
    let high: Double

    var body: some View {
        let cells = HourGrid.cells(timeline, days: 7)
        let marks = HourGrid.standouts(cells, low: low, high: high)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let worstColor = marks.worstIsHigh ? ColorTheme.current.high : ColorTheme.current.low
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "square.grid.3x3.fill").foregroundStyle(.teal)
                Text("Week by hour").scaledFont(size: 13, weight: .bold, design: .rounded)
            }
            Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                if marks.steadiest != nil || marks.worst != nil {
                    GridRow {
                        Color.clear.frame(width: 8, height: 1)
                        ForEach(0..<24, id: \.self) { h in
                            Group {
                                if h == marks.steadiest {
                                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                                } else if h == marks.worst {
                                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(worstColor)
                                } else {
                                    Color.clear.frame(width: 0)
                                }
                            }
                            .scaledFont(size: 7, weight: .bold)
                            .frame(height: 9)
                            .fixedSize(horizontal: true, vertical: false)
                            // minWidth 0: the icon may overflow its narrow column instead of widening
                            // the grid (24 columns of 9–10 pt pushed the whole Stats page off-screen).
                            .frame(minWidth: 0, maxWidth: .infinity)
                        }
                    }
                }
                ForEach(0..<cells.count, id: \.self) { d in
                    let day = calendar.date(byAdding: .day, value: d - (cells.count - 1), to: today)!
                    GridRow {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .scaledFont(size: 7)
                            .foregroundStyle(.secondary)
                            .frame(width: 8)
                        ForEach(0..<24, id: \.self) { h in
                            Rectangle()
                                .fill(color(cells[d][h]))
                                .rangePattern(cells[d][h].flatMap { RangePatterns.kind($0, low: low, high: high) },
                                              color: .black.opacity(0.55), spacing: 3)
                                .frame(height: 7)
                        }
                    }
                }
                GridRow {
                    Color.clear.frame(width: 8, height: 1)
                    ForEach(0..<24, id: \.self) { h in
                        Text(h % 6 == 0 ? "\(h)" : "")
                            .scaledFont(size: 7)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            .gridColumnAlignment(.leading)
                    }
                }
            }
            if marks.steadiest != nil || marks.worst != nil {
                HStack(spacing: 8) {
                    if let h = marks.steadiest {
                        Label("Steadiest \(hourText(h))", systemImage: "trophy.fill")
                            .foregroundStyle(.yellow)
                    }
                    if let h = marks.worst {
                        Label(marks.worstIsHigh ? L("Often high \(hourText(h))") : L("Often low \(hourText(h))"),
                              systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(worstColor)
                    }
                }
                .scaledFont(size: 9, weight: .semibold)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Week by hour")
        .accessibilityValue(spoken(cells))
    }

    private func color(_ v: Double?) -> Color {
        guard let v else { return .white.opacity(0.06) }
        let theme = ColorTheme.current
        if v < AlertManager.urgentLowMgdl { return theme.veryLow }
        if v < low { return theme.low }
        if v > 250 { return theme.veryHigh }
        if v > high { return theme.high }
        return theme.inRange.opacity(0.85)
    }

    private func hourText(_ h: Int) -> String { String(format: "%02d:00", h) }

    /// The hours that most often average out of range.
    private func spoken(_ cells: [[Double?]]) -> String {
        var lows = Array(repeating: 0, count: 24), highs = Array(repeating: 0, count: 24)
        for row in cells { for (h, v) in row.enumerated() {
            if let v, v < low { lows[h] += 1 }
            if let v, v > high { highs[h] += 1 }
        } }
        var parts: [String] = []
        if let h = highs.indices.max(by: { highs[$0] < highs[$1] }), highs[h] >= 2 {
            parts.append(L("Often high around \(h):00"))
        }
        if let h = lows.indices.max(by: { lows[$0] < lows[$1] }), lows[h] >= 2 {
            parts.append(L("often low around \(h):00"))
        }
        guard let first = parts.first else { return L("No hour stands out") }
        parts[0] = first.prefix(1).uppercased(with: .current) + first.dropFirst()
        return parts.joined(separator: ", ")
    }
}

// MARK: - Hero background (glance style)

/// The glance style fills the page with the range colour; the others keep the
/// tinted gradient. At night the solid colour is toned down.
struct HeroBackground: ViewModifier {
    let tint: Color
    let glance: Bool
    var now: Date = .now
    /// Falling or rising fast lights the matching screen edge (not at night).
    var trend: Trend = .unknown
    @Environment(\.nightLook) private var night

    func body(content: Content) -> some View {
        if glance {
            content
                .containerBackground(for: .tabView) {
                    ZStack {
                        LinearGradient(colors: [tint, tint.opacity(night ? 0.45 : 0.82)],
                                       startPoint: .top, endPoint: .bottom)
                            .opacity(night ? 0.6 : 1)
                        if !night { EdgeGlow(trend: trend) }
                    }
                }
                .brightness(night ? -0.12 : 0)
        } else if night {
            content.pageBackground(tint)
        } else {
            // The range colour on top, with a hint of the sky below it.
            let sky = Self.sky(SkyPhase.at(now))
            content.containerBackground(for: .tabView) {
                ZStack {
                    AppBackground()
                    HeroMesh(tint: tint)
                    LinearGradient(stops: [.init(color: tint.opacity(0.38), location: 0),
                                           .init(color: tint.opacity(0.1), location: 0.45),
                                           .init(color: sky.color.opacity(sky.strength), location: 0.78),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    // Drifts as the wrist tilts, for a touch of depth.
                    TiltGlow(tint: tint)
                    EdgeGlow(trend: trend)
                }
            }
        }
    }

    private static func sky(_ phase: SkyPhase) -> (color: Color, strength: Double) {
        switch phase {
        case .dawn: return (Color(red: 1.0, green: 0.55, blue: 0.25), 0.22)
        case .day: return (Color(red: 0.35, green: 0.65, blue: 1.0), 0.10)
        case .dusk: return (Color(red: 0.75, green: 0.30, blue: 0.70), 0.22)
        case .night: return (Color(red: 0.15, green: 0.18, blue: 0.55), 0.22)
        }
    }
}

// MARK: - Low recovery

/// After treating a low: readings since then against a rough expected climb,
/// with the low line dashed and a dot where the climb "should" be now.
struct RecoveryChart: View {
    let treatment: LowTreatment.Active
    let readings: [GlucoseReading]
    let carbs: Double
    let low: Double
    let now: Date

    var body: some View {
        let start = treatment.startedAt
        let before = start.addingTimeInterval(-10 * 60)
        let actual = readings.filter { $0.date >= before && $0.date <= now }
        let startMgdl = readings.min {
            abs($0.date.timeIntervalSince(start)) < abs($1.date.timeIntervalSince(start))
        }?.mgdl ?? low - 10
        let path = LowTreatment.expectedPath(from: start, startMgdl: startMgdl, carbs: carbs,
                                             recheckAt: treatment.recheckAt)
        let dot = now < treatment.recheckAt ? LowTreatment.expected(at: now, on: path) : nil
        let xEnd = max(treatment.recheckAt, now).addingTimeInterval(2 * 60)
        let values = actual.map(\.mgdl) + path.map(\.mgdl) + [low]
        let yLow = (values.min() ?? low) - 8
        let yHigh = (values.max() ?? low) + 8
        let latest = actual.last

        Chart {
            RuleMark(y: .value("Low", low))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .foregroundStyle(GlucoseRange.inRange.color.opacity(0.7))
            RuleMark(x: .value("Treated", start))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(GlucoseRange.low.color.opacity(0.5))
            ForEach(path, id: \.date) { p in
                LineMark(x: .value("Time", p.date), y: .value("Glucose", p.mgdl), series: .value("Line", "expected"))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                    .foregroundStyle(.white.opacity(0.45))
                    .interpolationMethod(.monotone)
            }
            ForEach(actual, id: \.date) { r in
                LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl), series: .value("Line", "actual"))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(.white)
                    .interpolationMethod(.monotone)
            }
            if let latest {
                PointMark(x: .value("Time", latest.date), y: .value("Glucose", latest.mgdl))
                    .symbolSize(28)
                    .foregroundStyle(GlucoseRange(latest.mgdl, low: low, high: .infinity).color)
            }
            if let dot {
                PointMark(x: .value("Time", dot.date), y: .value("Glucose", dot.mgdl))
                    .symbol(Circle().strokeBorder(lineWidth: 1.5))
                    .symbolSize(36)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .chartXScale(domain: before...xEnd)
        .chartYScale(domain: yLow...yHigh)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.35)))
        .animation(.smooth, value: actual.count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recovery after treating")
        .accessibilityValue(spoken(latest: latest, startMgdl: startMgdl, path: path))
    }

    private func spoken(latest: GlucoseReading?, startMgdl: Double, path: [LowTreatment.PathPoint]) -> String {
        let unit = AppGroup.unit
        var parts = [L("Started at \(unit.format(startMgdl))")]
        if let latest { parts.append(L("now \(unit.format(latest.mgdl))")) }
        if let end = path.last { parts.append(L("roughly \(unit.format(end.mgdl)) expected by the recheck")) }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Night sky

/// Last night drawn on a dark sky: the curve glows, lows get a moon, and the
/// night runs from bedtime on the left to wake time on the right.
struct NightSkyView: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let snapshot = store.snapshot,
               let night = NightSummary.lastNight(),
               let report = NightSummary.report(store.timeline, night: night,
                                                low: snapshot.targetLow, high: snapshot.targetHigh) {
                content(report, night: night, low: snapshot.targetLow, high: snapshot.targetHigh)
            } else {
                Text("Not enough readings from last night.")
                    .scaledFont(size: 12)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .containerBackground(sky, for: .navigation)
        .navigationTitle("Last night")
    }

    private var sky: LinearGradient {
        LinearGradient(colors: [Color(red: 0.03, green: 0.05, blue: 0.18),
                                Color(red: 0.08, green: 0.06, blue: 0.25),
                                Color(red: 0.20, green: 0.10, blue: 0.22)],
                       startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private func content(_ report: NightReport, night: DateInterval, low: Double, high: Double) -> some View {
        let unit = store.unit
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let values = report.slots.map(\.mgdl) + [low, high]
        let yDomain = ((values.min() ?? low) - 15)...((values.max() ?? high) + 25)

        VStack(spacing: 4) {
            ZStack {
                Stars()
                    .phaseAnimator(reduceMotion ? [1.0] : [0.55, 1.0]) { s, p in s.opacity(p) }
                        animation: { _ in .easeInOut(duration: 2.4) }
                    .accessibilityHidden(true)

                Chart {
                    RectangleMark(xStart: .value("Start", night.start), xEnd: .value("End", night.end),
                                  yStart: .value("Low", low), yEnd: .value("High", high))
                        .foregroundStyle(GlucoseRange.inRange.color.opacity(0.10))
                    ForEach(report.slots, id: \.date) { r in
                        AreaMark(x: .value("Time", r.date), yStart: .value("Floor", yDomain.lowerBound),
                                 yEnd: .value("Glucose", r.mgdl))
                            .foregroundStyle(LinearGradient(colors: [.white.opacity(0.18), .clear],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl))
                            .foregroundStyle(.white)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .interpolationMethod(.monotone)
                            .shadow(color: .white.opacity(0.7), radius: 4)
                    }
                    ForEach(report.lowEpisodes, id: \.self) { d in
                        let near = report.slots.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
                        PointMark(x: .value("Time", d), y: .value("Glucose", near?.mgdl ?? low))
                            .symbol {
                                Image(systemName: "moon.fill")
                                    .scaledFont(size: 11, weight: .bold)
                                    .foregroundStyle(GlucoseRange.low.color)
                                    .shadow(color: GlucoseRange.low.color, radius: 4)
                            }
                    }
                    ForEach(report.pressureLows, id: \.start) { p in
                        RuleMark(x: .value("Pressure", p.start))
                            .foregroundStyle(.white.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    }
                    PointMark(x: .value("Time", report.lowest.date), y: .value("Glucose", report.lowest.mgdl))
                        .symbolSize(30)
                        .foregroundStyle(GlucoseRange(report.lowest.mgdl, low: low, high: high).color)
                        .annotation(position: .bottom, spacing: 2) {
                            Text(unit.format(report.lowest.mgdl))
                                .scaledFont(size: 9, weight: .bold, design: .rounded)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                }
                .chartXScale(domain: night.start...night.end)
                .chartYScale(domain: yDomain)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .accessibilityHidden(true)
            }
            .frame(maxHeight: .infinity)

            HStack {
                Label(time(night.start), systemImage: "moon.zzz.fill")
                    .foregroundStyle(.indigo)
                Spacer()
                Label(time(night.end), systemImage: "sunrise.fill")
                    .foregroundStyle(.orange)
            }
            .scaledFont(size: 10, weight: .semibold, design: .rounded)
            .labelStyle(.titleAndIcon)

            Text(summary(report, unit: unit))
                .scaledFont(size: 11, weight: .medium)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityChartDescriptor(GlucoseAudioGraph(title: L("Last night"), points: report.slots, unit: unit,
                                                        low: low, high: high))
        .accessibilityLabel("Last night, \(time(night.start)) to \(time(night.end))")
        .accessibilityValue(summary(report, unit: unit) + L(". Lowest \(unit.format(report.lowest.mgdl)) at \(time(report.lowest.date))"))
    }

    private func summary(_ r: NightReport, unit: GlucoseUnit) -> String {
        let percent = L("\(Int((r.inRange * 100).rounded()))% in range")
        let pressure = r.pressureLows.isEmpty ? "" : L(" · \(r.pressureLows.count) likely pressure")
        switch r.lowEpisodes.count {
        case 0: return L("\(percent) · no lows") + pressure
        case 1: return L("\(percent) · 1 low") + pressure
        default: return L("\(percent) · \(r.lowEpisodes.count) lows") + pressure
        }
    }
}

/// A fixed scatter of stars (same every time, so it doesn't jump around).
private struct Stars: View {
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 11) / Double(1 << 53)
            }
            for _ in 0..<40 {
                let x = next() * size.width, y = next() * size.height * 0.7
                let r = 0.4 + next() * 1.1
                context.opacity = 0.35 + next() * 0.6
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)), with: .color(.white))
            }
        }
    }
}

// MARK: - Sensor history

/// Every sensor the watch has seen: how long each lasted against its planned
/// life, with gaps in readings cut out of the bar.
struct SensorHistoryView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var log = SensorLog.load()

    var body: some View {
        TimelineView(.everyMinute) { context in
            let bars = SensorLog.bars(log, readings: store.timeline, now: context.date)
            let slots = HistoryStore.slots(days: 90, now: context.date)
            let ranges = SensorRange.shares(bars, slots: slots,
                                            low: store.snapshot?.targetLow ?? 70,
                                            high: store.snapshot?.targetHigh ?? 180)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if bars.isEmpty {
                        Text("No sensors recorded yet. Each new sensor is added here once the watch sees it.")
                            .scaledFont(size: 11)
                            .foregroundStyle(.secondary)
                    } else {
                        SensorStrip(bars: bars)
                            .frame(height: 12)
                        summary(bars)
                        if let current = bars.last, current.isCurrent {
                            SensorSiteCard(current: current, previous: bars.dropLast().last?.site) {
                                setSite($0, current)
                            }
                        }
                        SensorSiteSummaryCard(summaries: SensorSite.summaries(bars))
                        best(bars, ranges)
                        SensorCompareCard(slots: slots, always: true)
                        FingerstickCard(always: true)
                        ForEach(bars.reversed()) { bar in
                            SensorBarRow(bar: bar, shares: ranges[bar.start]) { setSite($0, bar) }
                        }
                        Text("Only sensors seen since this was added. Gaps show where no readings came in for an hour or more.")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Sensors")
        .onAppear {
            #if DEBUG
            SensorSite.seedDemo()
            #endif
            log = SensorLog.load()
        }
    }

    private func setSite(_ site: SensorSite?, _ bar: SensorLog.Bar) {
        SensorLog.setSite(site, activated: bar.start)
        log = SensorLog.load()
        if bar.isCurrent { Task { await SensorReminder.siteChanged(store.snapshot) } }
    }

    /// Which sensor kept you in range best and worst, once two can be compared.
    @ViewBuilder
    private func best(_ bars: [SensorLog.Bar], _ ranges: [Date: [GlucoseRange: Double]]) -> some View {
        let scored = bars.compactMap { bar in ranges[bar.start].map { (bar, $0[.inRange] ?? 0) } }
        if scored.count >= 2, let top = scored.max(by: { $0.1 < $1.1 }), let low = scored.min(by: { $0.1 < $1.1 }),
           top.1 - low.1 >= 0.05 {
            HStack(spacing: 4) {
                Image(systemName: "rosette").foregroundStyle(GlucoseRange.inRange.color)
                Text("Best \(top.0.start.formatted(.dateTime.month(.abbreviated).day())) · \(Int((top.1 * 100).rounded()))%")
                Text("·").foregroundStyle(.secondary)
                Text("lowest \(Int((low.1 * 100).rounded()))%").foregroundStyle(.secondary)
            }
            .scaledFont(size: 10, weight: .semibold, design: .rounded)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    private func summary(_ bars: [SensorLog.Bar]) -> some View {
        let finished = bars.filter { !$0.isCurrent }
        if !finished.isEmpty {
            let average = finished.map(\.days).reduce(0, +) / Double(finished.count)
            let early = finished.filter(\.endedEarly).count
            Text(LF("Average %.1f days", average) + (early > 0 ? L(" · \(early) ended early") : ""))
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(.secondary)
        }
    }
}

/// All sensors end to end on one line, oldest on the left; dark breaks where
/// one ended before the next started.
private struct SensorStrip: View {
    let bars: [SensorLog.Bar]

    var body: some View {
        GeometryReader { geo in
            let start = bars.first?.start ?? .now
            let end = bars.map { max($0.end, $0.isCurrent ? $0.plannedEnd : $0.end) }.max() ?? .now
            let span = max(end.timeIntervalSince(start), 1)
            let x = { (d: Date) in geo.size.width * d.timeIntervalSince(start) / span }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                ForEach(bars) { bar in
                    let color = SensorBarRow.color(bar)
                    if bar.isCurrent {
                        // Still to come: faint.
                        Capsule().fill(color.opacity(0.25))
                            .frame(width: max(x(bar.plannedEnd) - x(bar.start) - 1, 2))
                            .offset(x: x(bar.start))
                    }
                    Capsule().fill(color.gradient)
                        .frame(width: max(x(bar.end) - x(bar.start) - 1, 2))
                        .offset(x: x(bar.start))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct SensorBarRow: View {
    let bar: SensorLog.Bar
    /// Low / in range / high over the sensor's life; nil with under a day of data.
    var shares: [GlucoseRange: Double]? = nil
    let setSite: (SensorSite?) -> Void

    static func color(_ bar: SensorLog.Bar) -> Color {
        bar.isCurrent ? GlucoseRange.inRange.color : bar.endedEarly ? .orange : .teal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            facts
            // The sensor in use has its own card above.
            if !bar.isCurrent { SensorSiteChip(site: bar.site, choose: setSite) }
        }
        .padding(8)
        .cardSurface(cornerRadius: 12, opacity: 0.07)
    }

    private var facts: some View {
        let color = Self.color(bar)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(bar.start, format: .dateTime.month(.abbreviated).day())
                    .scaledFont(size: 12, weight: .bold, design: .rounded)
                if bar.isCurrent {
                    Text("NOW")
                        .scaledFont(size: 8, weight: .heavy)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(color.opacity(0.25)))
                        .foregroundStyle(color)
                }
                Spacer(minLength: 0)
                Text(LF("%.1f d", bar.days))
                    .scaledFont(size: 12, weight: .semibold, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            GeometryReader { geo in
                let planned = max(bar.plannedEnd.timeIntervalSince(bar.start), 1)
                let x = { (d: Date) in geo.size.width * min(max(d.timeIntervalSince(bar.start) / planned, 0), 1) }
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(color.gradient).frame(width: max(x(bar.end), 3))
                    ForEach(bar.gaps, id: \.start) { gap in
                        Rectangle().fill(.black.opacity(0.85))
                            .frame(width: max(x(gap.end) - x(gap.start), 1.5))
                            .offset(x: x(gap.start))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)
            if let shares {
                HStack(spacing: 5) {
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            ForEach([GlucoseRange.low, .inRange, .high], id: \.self) { band in
                                let share = shares[band] ?? 0
                                if share > 0 {
                                    Rectangle().fill(band.color)
                                        .frame(width: max(1.5, (geo.size.width - 2) * share))
                                }
                            }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 4)
                    Text("\(Int(((shares[.inRange] ?? 0) * 100).rounded()))% in range")
                        .scaledFont(size: 9, weight: .semibold, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(GlucoseRange.inRange.color)
                        .fixedSize()
                }
            }
            if bar.endedEarly || !bar.gaps.isEmpty {
                Text(detail)
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sensor started \(bar.start.formatted(date: .abbreviated, time: .omitted))")
        .accessibilityValue(spokenValue)
    }

    /// Split out of the modifier: as one expression it was too slow for
    /// some compilers to type-check.
    private var spokenValue: String {
        var text = LF("%.1f days", bar.days)
        if bar.isCurrent { text += L(", in use") }
        if let shares {
            let inRange: Double = shares[.inRange] ?? 0
            text += L(", \(Int((inRange * 100).rounded())) percent in range")
        }
        if !detail.isEmpty { text += ". " + detail }
        return text
    }

    private var detail: String {
        var parts: [String] = []
        if bar.endedEarly {
            let short = bar.plannedEnd.timeIntervalSince(bar.end) / 86_400
            parts.append(LF("Ended %.1f days early", short))
        }
        if !bar.gaps.isEmpty {
            let hours = bar.gaps.map(\.duration).reduce(0, +) / 3600
            parts.append(plural(bar.gaps.count, "1 gap", "\(bar.gaps.count) gaps") + LF(" · %.0f h without data", hours))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Steadiness wave

/// Today's swings as a moving wave: calm when steady, choppy when not. Below
/// it, the last two weeks as a bar per day with the calmest and roughest days.
struct SteadinessCard: View {
    let timeline: [GlucoseReading]
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Bars run from this CV to `scaleTop`.
    private static let scaleBottom = 10.0
    private static let scaleTop = 60.0

    private static func fraction(_ cv: Double) -> CGFloat {
        CGFloat(min(max((cv - scaleBottom) / (scaleTop - scaleBottom), 0), 1))
    }

    var body: some View {
        let cv = Steadiness.todayCV(timeline)
        let days = Steadiness.daily(timeline)
        if cv != nil || days.count >= 3 {
            let level = cv.map(Steadiness.init(cv:))
            let color = level.map(color) ?? .secondary
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "water.waves").foregroundStyle(color)
                    Text(level?.label ?? L("Steadiness")).scaledFont(size: 13, weight: .bold, design: .rounded)
                    Spacer(minLength: 0)
                    if let cv {
                        Text("CV \(Int(cv.rounded()))%")
                            .scaledFont(size: 11, weight: .semibold, design: .rounded)
                            .foregroundStyle(color)
                    }
                }
                if let cv {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !visible || reduceMotion)) { context in
                        Wave(cv: cv, phase: context.date.timeIntervalSinceReferenceDate)
                            .stroke(color.gradient, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .background(
                                Wave(cv: cv, phase: context.date.timeIntervalSinceReferenceDate * 0.7 + 1.3)
                                    .stroke(color.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            )
                    }
                    .frame(height: 26)
                }
                if days.count >= 3 { twoWeeks(days) }
                Text("How much readings swing around their average. Under 36% counts as stable.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .cardSurface(cornerRadius: 14, opacity: 0.08)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Steadiness")
            .accessibilityValue(spoken(cv: cv, level: level, days: days))
        }
    }

    /// One bar per day, the 36% line dashed, the calmest and roughest named.
    private func twoWeeks(_ days: [Steadiness.Day]) -> some View {
        let calm = days.min { $0.cv < $1.cv }, rough = days.max { $0.cv < $1.cv }
        let overall = Steadiness.overall(timeline)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text("14 days")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                if let overall {
                    Text("CV \(Int(overall.rounded()))%")
                        .scaledFont(size: 10, weight: .bold, design: .rounded)
                        .foregroundStyle(color(Steadiness(cv: overall)))
                }
                Spacer(minLength: 0)
            }
            GeometryReader { geo in
                let h = geo.size.height
                let line = h * (1 - Self.fraction(36))
                ZStack(alignment: .bottomLeading) {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: line))
                        p.addLine(to: CGPoint(x: geo.size.width, y: line))
                    }
                    .stroke(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(days, id: \.date) { day in
                            let mark = day == calm || day == rough
                            Capsule()
                                .fill(color(Steadiness(cv: day.cv)).opacity(mark ? 1 : 0.5))
                                .frame(width: 7, height: max(4, h * Self.fraction(day.cv)))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .frame(height: 30)
            HStack(spacing: 6) {
                if let calm { dayLabel(L("Calmest"), calm) }
                Spacer(minLength: 0)
                if let rough, rough != calm { dayLabel(L("Roughest"), rough) }
            }
        }
        .padding(.top, 2)
    }

    private func dayLabel(_ title: String, _ day: Steadiness.Day) -> some View {
        HStack(spacing: 2) {
            Text("\(title) \(day.date.formatted(.dateTime.weekday(.abbreviated)))")
                .foregroundStyle(.secondary)
            Text("\(Int(day.cv.rounded()))%")
                .foregroundStyle(color(Steadiness(cv: day.cv)))
        }
        .scaledFont(size: 9, weight: .semibold)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func spoken(cv: Double?, level: Steadiness?, days: [Steadiness.Day]) -> String {
        var parts: [String] = []
        if let cv, let level { parts.append(L("Today \(level.label), variation \(Int(cv.rounded())) percent")) }
        if days.count >= 3, let calm = days.min(by: { $0.cv < $1.cv }), let rough = days.max(by: { $0.cv < $1.cv }) {
            parts.append(L("calmest \(calm.date.formatted(.dateTime.weekday(.wide))) \(Int(calm.cv.rounded())) percent"))
            parts.append(L("roughest \(rough.date.formatted(.dateTime.weekday(.wide))) \(Int(rough.cv.rounded())) percent"))
        }
        return parts.joined(separator: ", ")
    }

    private func color(_ level: Steadiness) -> Color {
        switch level {
        case .smooth: return GlucoseRange.inRange.color
        case .someSwings: return .yellow
        case .bumpy: return GlucoseRange.high.color
        }
    }
}

/// A sine wave whose height and choppiness grow with the CV.
private struct Wave: Shape {
    let cv: Double
    var phase: Double

    func path(in rect: CGRect) -> Path {
        // 0 at a CV of 10%, 1 at 50% and above.
        let t = min(max((cv - 10) / 40, 0), 1)
        let amplitude = rect.height / 2 * (0.12 + 0.85 * t)
        let waves = 1.5 + 3 * t
        let chop = 0.35 * t
        var path = Path()
        let steps = 60
        for i in 0...steps {
            let x = Double(i) / Double(steps)
            let a = 2 * .pi * (x * waves) - phase * 2
            let y = sin(a) + chop * sin(a * 2.7 + phase * 3)
            let point = CGPoint(x: rect.minX + rect.width * x,
                                y: rect.midY - amplitude * y / (1 + chop))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

// MARK: - Count-up percent

/// A percent that counts up from zero each time the Stats page comes into view.
struct CountUpPercent: View {
    let value: Int
    @State private var shown = 0.0
    @Environment(\.statsVisible) private var visible

    var body: some View {
        CountingText(value: shown) { L("\(Int($0.rounded()))%") }
            .playWhenSeen(pageVisible: visible) { play() }
            .onChange(of: value) { _, v in withAnimation(.snappy) { shown = Double(v) } }
            .accessibilityLabel("\(value) percent")
    }

    private func play() {
        shown = 0
        withAnimation(.easeOut(duration: 0.9)) { shown = Double(value) }
    }
}

// MARK: - Sensor warm-up

/// While a new sensor warms up there are no readings: the page shows the
/// warm-up filling in, with the time left, instead of an empty dial.
struct WarmupHero: View {
    let sensor: SensorInfo
    let snapshot: GlucoseSnapshot
    let unit: GlucoseUnit
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.nightLook) private var night

    static func shows(_ snapshot: GlucoseSnapshot, now: Date) -> Bool {
        guard let sensor = snapshot.sensor, sensor.warmupProgress(at: now) != nil else { return false }
        // Readings from the new sensor take over as soon as they arrive.
        return snapshot.current.date < sensor.activated
    }

    private var still: Bool { reduceMotion || dimmed }

    var body: some View {
        let progress = sensor.warmupProgress(at: now) ?? 1
        let yellow = Color.yellow
        VStack(spacing: 4) {
            let title = Text("New sensor").scaledFont(size: 15, weight: .bold, design: .rounded)
            // The pill goes first when space is short: the countdown says it too.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    title.fixedSize()
                    Text("WARMING UP")
                        .foregroundStyle(yellow)
                        .heroPill(yellow)
                        .fixedSize()
                }
                title.lineLimit(1).minimumScaleFactor(0.7)
            }
            ZStack {
                WarmupTicks(progress: progress, minutes: sensor.warmupMinutes, color: yellow)
                    .animation(.easeInOut(duration: 1), value: progress)
                // A slow warm pulse behind the countdown: the sensor is busy.
                Circle()
                    .fill(RadialGradient(colors: [Color.orange.opacity(0.35), .clear],
                                         center: .center, startRadius: 0, endRadius: 50))
                    .padding(14)
                    .phaseAnimator(still ? [1.0] : [0.75, 1.1]) { v, p in v.scaleEffect(p).opacity(p - 0.1) }
                        animation: { _ in .easeInOut(duration: 2.2) }
                    .accessibilityHidden(true)
                // Kept inside the square that fits in the ring (about 70% of
                // its width), shrinking rather than spilling over the ring.
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height) * 0.66
                    VStack(spacing: 0) {
                        Image(systemName: "sensor.fill")
                            .scaledFont(size: 15, weight: .bold)
                            .foregroundStyle(yellow)
                            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !still)
                        Text(timerInterval: now...max(now, sensor.warmupEnds), countsDown: true)
                            .scaledFont(size: 24, weight: .heavy, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(LinearGradient(colors: [.white, yellow], startPoint: .top, endPoint: .bottom))
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                        Text("until \(sensor.warmupEnds.formatted(date: .omitted, time: .shortened))")
                            .scaledFont(size: 10, weight: .medium)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(width: side, height: side)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(.horizontal, 22)
            .frame(maxHeight: .infinity)
            TimelineView(.periodic(from: snapshot.current.date, by: 1)) { tick in
                HStack(spacing: 4) {
                    Circle().fill(Color.gray).frame(width: 5, height: 5)
                    Text("Last \(unit.format(snapshot.current.mgdl)) · \(ReadingAge.short(tick.date.timeIntervalSince(snapshot.current.date)))")
                }
            }
                .scaledFont(size: 11, weight: .medium)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .containerBackground(for: .tabView) {
            if night {
                LinearGradient(colors: [Color(red: 0.30, green: 0.02, blue: 0.05),
                                        Color(red: 0.10, green: 0.0, blue: 0.02), .black],
                               startPoint: .top, endPoint: .bottom)
            } else {
                ZStack {
                    AppBackground(glow: yellow.opacity(0.7))
                    HeroMesh(tint: .orange)
                }
            }
        }
        .brightness(night ? -0.12 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New sensor warming up")
        .accessibilityValue("Ready at \(sensor.warmupEnds.formatted(date: .omitted, time: .shortened)). Last reading \(unit.format(snapshot.current.mgdl))")
    }
}

/// One tick per minute of warm-up around the ring: done minutes lit amber to
/// yellow, the rest faint, with a glowing head where it has got to.
private struct WarmupTicks: View, Animatable {
    var progress: Double
    let minutes: Int
    let color: Color

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let count = max(minutes, 12)
            let r = min(size.width, size.height) / 2 - 5   // room for the head's glow
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<count {
                let f = Double(i) / Double(count)
                let angle = f * 2 * .pi - .pi / 2
                let major = i % 5 == 0
                let outer = r - 2, inner = r - (major ? 12 : 9)
                var path = Path()
                path.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
                path.addLine(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
                let done = f < progress
                let shade = done ? Color(hue: 0.08 + 0.07 * f, saturation: 1, brightness: 1) : Color.white.opacity(0.18)
                context.stroke(path, with: .color(shade), style: StrokeStyle(lineWidth: major ? 3 : 2, lineCap: .round))
            }
            // Head: where the warm-up has got to.
            let angle = progress * 2 * .pi - .pi / 2
            let hr = r - 7
            let head = CGPoint(x: center.x + cos(angle) * hr, y: center.y + sin(angle) * hr)
            var glow = context
            glow.addFilter(.blur(radius: 5))
            glow.fill(Path(ellipseIn: CGRect(x: head.x - 8, y: head.y - 8, width: 16, height: 16)), with: .color(color.opacity(0.9)))
            context.fill(Path(ellipseIn: CGRect(x: head.x - 5, y: head.y - 5, width: 10, height: 10)), with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Runs `action` when the view scrolls into sight (watchOS 11+), so an
    /// animation below the fold plays when you reach it. On watchOS 10: on
    /// appear and each time the page comes into view.
    /// `threshold` is the share of the view that must be visible; lower it for tall cards.
    func playWhenSeen(pageVisible: Bool, threshold: Double = 0.8, _ action: @escaping () -> Void) -> some View {
        modifier(PlayWhenSeen(pageVisible: pageVisible, threshold: threshold, action: action))
    }
}

private struct PlayWhenSeen: ViewModifier {
    let pageVisible: Bool
    let threshold: Double
    let action: () -> Void
    /// In the scroll view's visible area (the page itself may be off screen).
    @State private var inView = false

    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content
                .onScrollVisibilityChange(threshold: threshold) { seen in
                    inView = seen
                    if seen && pageVisible { action() }
                }
                // Already in view on a page you just swiped to.
                .onChange(of: pageVisible) { _, now in if now && inView { action() } }
        } else {
            content
                .onAppear(perform: action)
                .onChange(of: pageVisible) { _, now in if now { action() } }
        }
    }
}

// MARK: - Sensor ready

/// Warm-up is over: the warm-up ring fills, flashes green and gives way to the dial.
struct SensorReadyBurst: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fill = 0.0
    @State private var flash = false
    @State private var check = false

    var body: some View {
        let green = GlucoseRange.inRange.color
        ZStack {
            Color.black.opacity(0.85)
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: fill)
                    .stroke(AngularGradient(colors: [.yellow, green], center: .center),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle()
                    .stroke(green, lineWidth: 10)
                    .blur(radius: 8)
                    .opacity(flash ? 0.9 : 0)
                    .scaleEffect(flash ? 1.12 : 1)
                VStack(spacing: 2) {
                    Image(systemName: "checkmark.circle.fill")
                        .scaledFont(size: 30, weight: .bold)
                        .foregroundStyle(green)
                        .scaleEffect(check ? 1 : 0.3)
                        .opacity(check ? 1 : 0)
                    Text("Sensor ready")
                        .scaledFont(size: 13, weight: .heavy, design: .rounded)
                        .opacity(check ? 1 : 0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, 34)
            .aspectRatio(1, contentMode: .fit)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sensor ready. Readings are live.")
        .accessibilityAddTraits(.isButton)
        .task {
            WKInterfaceDevice.current().play(.success)
            if reduceMotion {
                fill = 1; check = true
            } else {
                withAnimation(.easeInOut(duration: 0.8)) { fill = 1 }
                try? await Task.sleep(for: .seconds(0.8))
                withAnimation(.easeOut(duration: 0.35)) { flash = true }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { check = true }
                try? await Task.sleep(for: .seconds(0.35))
                withAnimation(.easeIn(duration: 0.5)) { flash = false }
            }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { onDone() }
        }
    }
}

// MARK: - Range patterns

extension EnvironmentValues {
    /// Stripes on lows and dots on highs, so the range doesn't rest on colour alone.
    @Entry var rangePatterns = false
}

enum RangePatterns {
    static let key = "rangePatterns"

    static func kind(_ mgdl: Double, low: Double, high: Double) -> Episodes.Kind? {
        mgdl < low ? .low : mgdl > high ? .high : nil
    }
}

/// Diagonal stripes for low, a dot grid for high.
struct PatternFill: View {
    let kind: Episodes.Kind
    var color: Color = .black.opacity(0.45)
    var spacing: CGFloat = 4

    var body: some View {
        Canvas { ctx, size in
            switch kind {
            case .low:
                var path = Path()
                var x = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += spacing
                }
                ctx.stroke(path, with: .color(color), lineWidth: max(spacing * 0.25, 0.8))
            case .high:
                let r = max(spacing * 0.2, 0.6)
                var y = spacing / 2
                var row = 0
                while y < size.height + r {
                    var x = row % 2 == 0 ? spacing / 2 : spacing
                    while x < size.width + r {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
                        x += spacing
                    }
                    y += spacing * 0.8
                    row += 1
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct RangePatternOverlay: ViewModifier {
    let kind: Episodes.Kind?
    let color: Color
    let spacing: CGFloat
    @Environment(\.rangePatterns) private var on

    func body(content: Content) -> some View {
        content.overlay {
            if on, let kind { PatternFill(kind: kind, color: color, spacing: spacing) }
        }
    }
}

extension View {
    /// Stripes (low) or dots (high) over this view when patterns are on in Settings.
    func rangePattern(_ kind: Episodes.Kind?, color: Color = .black.opacity(0.45), spacing: CGFloat = 4) -> some View {
        modifier(RangePatternOverlay(kind: kind, color: color, spacing: spacing))
    }
}

/// Patterned zones below the low and above the high line of a chart.
struct ChartZonePatterns: View {
    let proxy: ChartProxy
    let low: Double?
    let high: Double?
    @Environment(\.rangePatterns) private var on

    var body: some View {
        GeometryReader { geo in
            if on, let plot = proxy.plotFrame {
                let frame = geo[plot]
                if let low, let y = proxy.position(forY: low), y < frame.height {
                    PatternFill(kind: .low, color: .white.opacity(0.16), spacing: 5)
                        .frame(width: frame.width, height: frame.height - max(y, 0))
                        .position(x: frame.midX, y: frame.minY + (max(y, 0) + frame.height) / 2)
                }
                if let high, let y = proxy.position(forY: high), y > 0 {
                    PatternFill(kind: .high, color: .white.opacity(0.16), spacing: 5)
                        .frame(width: frame.width, height: min(y, frame.height))
                        .position(x: frame.midX, y: frame.minY + min(y, frame.height) / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
