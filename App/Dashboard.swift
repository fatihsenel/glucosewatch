import SwiftUI
import Charts
import WatchKit

// MARK: - Palette

extension GlucoseRange {
    /// From the colour theme picked in Settings.
    var color: Color { ColorTheme.current.color(self) }

    var label: String {
        switch self {
        case .low: return L("LOW")
        case .inRange: return L("IN RANGE")
        case .high: return L("HIGH")
        }
    }
}

extension GlucoseSnapshot {
    var range: GlucoseRange { GlucoseRange(current.mgdl, low: targetLow, high: targetHigh) }

    func range(of reading: GlucoseReading) -> GlucoseRange {
        GlucoseRange(reading.mgdl, low: targetLow, high: targetHigh)
    }

    /// All readings including the current one, oldest first, de-duplicated.
    var allReadings: [GlucoseReading] {
        var points = history.filter { $0.date < current.date.addingTimeInterval(-60) }
        points.append(current)
        return points
    }

    /// Change versus the most recent history point at least 10 minutes older.
    var delta: (mgdl: Double, minutes: Int)? {
        guard let previous = history.last(where: { current.date.timeIntervalSince($0.date) >= 600 }) else { return nil }
        return (current.mgdl - previous.mgdl, Int(current.date.timeIntervalSince(previous.date) / 60))
    }
}

extension Trend {
    /// Rotation for an `arrow.right` symbol.
    var angle: Angle {
        switch self {
        case .risingFast: return .degrees(-90)
        case .rising: return .degrees(-45)
        case .stable, .unknown: return .degrees(0)
        case .falling: return .degrees(45)
        case .fallingFast: return .degrees(90)
        }
    }

    var word: String {
        switch self {
        case .risingFast: return L("Rising fast")
        case .rising: return L("Rising")
        case .stable: return L("Steady")
        case .falling: return L("Falling")
        case .fallingFast: return L("Falling fast")
        case .unknown: return "—"
        }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @EnvironmentObject private var store: GlucoseStore
    @EnvironmentObject private var closeWatch: CloseWatch
    /// The meal entry, opened from the Log Carbs control.
    @State private var loggingMeal = false
    /// The lab A1c entry, from the result reminder.
    @State private var labSlots: [GlucoseReading]?
    @AppStorage(A1cReminder.pendingKey, store: AppGroup.defaults) private var labPending = false
    /// "Safe to drive?", from the Control Center button.
    @State private var driveCheck = false
    /// The bedtime check, from the Control Center button or the Smart Stack.
    @State private var bedtimeCheck = false
    @State private var signalHelp = false
    @State private var speedDial = false
    /// "Your week", from the weekly notification.
    @AppStorage(WeeklyReport.pendingKey, store: AppGroup.defaults) private var weekPending = false
    @State private var weekRecap = false
    @State private var sensorHistory = false
    /// What happened while the app wasn't looked at, on coming back after a few hours.
    @State private var away: AwaySummary?
    @State private var awayFrom: Date?
    @AppStorage(AwaySummary.enabledKey) private var awayEnabled = true
    @Environment(\.scenePhase) private var scenePhase
    /// The first-run tour, after a sign-in from the sign-in page.
    @AppStorage(FirstRunTour.key) private var tourPending = false
    /// Visible page, so the Stats page only celebrates while it's on screen.
    @State private var page = DashboardView.startPage
    private static var startPage: Int {
        #if DEBUG
        // START_PAGE=2 opens on Stats (0 main, 1 History, 2 Stats, 3 Patterns).
        return Int(ProcessInfo.processInfo.environment["START_PAGE"] ?? "") ?? 0
        #else
        return 0
        #endif
    }
    /// Last night's card, shown once on the first open after the night ends.
    @State private var morning: DateInterval?
    @AppStorage(MorningCard.enabledKey) private var morningEnabled = true
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    private var wristDown: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["AMBIENT_DEMO"] == "1" { return true }
        #endif
        return luminanceReduced
    }
    /// Yesterday was a good day: a one-time cheer.
    @State private var cheer: DayEndCheer?
    /// When History was last reached from the main screen; the number flies into the chart.
    @State private var flight: Date?
    @AppStorage(DayEnd.enabledKey) private var cheerEnabled = true
    @State private var cheerReplayed = false

    /// LOADING_DEMO=1 (debug builds): stay on the loading placeholder, for screenshots.
    private static var loadingDemo: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["LOADING_DEMO"] == "1"
        #else
        false
        #endif
    }

    /// Links from complications (a page) and controls (an action).
    private func open(_ url: URL) {
        if let target = DeepLink.page(from: url) { withAnimation { page = target } }
        switch DeepLink.action(from: url) {
        case .closeWatch:
            withAnimation { page = 0 }
            if !closeWatch.isActive { closeWatch.start(store: store) }
        case .logMeal:
            loggingMeal = true
        case .driveCheck:
            withAnimation { page = 0 }
            driveCheck = true
        case .bedtimeCheck:
            withAnimation { page = 0 }
            bedtimeCheck = true
        case .signal:
            withAnimation { page = 0 }
            signalHelp = true
        case .speed:
            withAnimation { page = 0 }
            speedDial = true
        case .week:
            weekRecap = true
        case .sensors:
            sensorHistory = true
        case .addA1cLab:
            withAnimation { page = 2 }
            labSlots = A1cSource.slots(HistoryStore.slots(days: A1cEstimate.days)) ?? []
        case .treatLow:
            // Same as "Treated": the hero shows the recheck countdown, with undo.
            withAnimation { page = 0 }
            guard store.treatment == nil else { return }
            Task {
                await store.treatLow()
                WKInterfaceDevice.current().play(.success)
            }
        case nil:
            break
        }
    }

    var body: some View {
        Group {
            if let snapshot = store.snapshot, !Self.loadingDemo {
                TabView(selection: $page) {
                    HeroPage(snapshot: snapshot, unit: store.unit, error: store.errorMessage, offline: store.isOffline,
                             minutesToLow: store.minutesToLow, minutesToHigh: store.minutesToHigh,
                             dialStyle: store.dialStyle,
                             openChart: { withAnimation(.snappy) { page = 1 } })
                        .tag(0)
                    ChartPage(snapshot: snapshot, timeline: store.timeline, events: store.events, unit: store.unit,
                              flight: flight)
                        .tag(1)
                        .environment(\.pageVisible, page == 1)
                    StatsPage(snapshot: snapshot, timeline: store.timeline, unit: store.unit)
                        .tag(2)
                        .environment(\.statsVisible, page == 2)
                    PatternPage(snapshot: snapshot, timeline: store.timeline, events: store.events, unit: store.unit)
                        .tag(3)
                        .environment(\.pageVisible, page == 3)
                }
                .tabViewStyle(.verticalPage)
                .onChange(of: page) { old, new in
                    guard old == 0, new == 1 else { return }
                    let start = Date.now
                    flight = start
                    Task {
                        try? await Task.sleep(for: .seconds(ChartPage.flightLength + 0.1))
                        if flight == start { flight = nil }
                    }
                }
                .onOpenURL(perform: open)
                #if DEBUG
                // Screenshots: OPEN_LINK=glucosewatch://log/meal (the watch simulator can't open URLs).
                .task {
                    if let link = ProcessInfo.processInfo.environment["OPEN_LINK"], let url = URL(string: link) {
                        try? await Task.sleep(for: .seconds(1))
                        open(url)
                    }
                }
                #endif
                .sheet(isPresented: $driveCheck) {
                    NavigationStack { DriveCheckView() }
                }
                .sheet(isPresented: $bedtimeCheck) {
                    NavigationStack { BedtimeCheckView() }
                }
                .sheet(isPresented: $signalHelp) {
                    NavigationStack { SignalHelpView() }
                }
                .sheet(isPresented: $speedDial) {
                    NavigationStack { SpeedDialView() }
                }
                .sheet(isPresented: $weekRecap) {
                    NavigationStack { WeekRecapView() }
                }
                .sheet(isPresented: $sensorHistory) {
                    NavigationStack { SensorHistoryView() }
                }
                .task(id: weekPending) {
                    guard weekPending else { return }
                    weekPending = false
                    open(DeepLink.week)
                }
                .sheet(isPresented: $loggingMeal) {
                    NavigationStack { EventEntryView(kind: .meal) }
                }
                .sheet(isPresented: Binding(get: { labSlots != nil }, set: { if !$0 { labSlots = nil } })) {
                    LabEntryView(slots: labSlots ?? [], suggested: nil) { A1cSource.changed() }
                }
                // A tapped result reminder: open the lab entry once the pages are up.
                .task(id: labPending) {
                    guard labPending else { return }
                    labPending = false
                    open(DeepLink.addA1cLab)
                }
                // Colours are read from Settings, so rebuild the pages when the theme changes.
                .id(store.theme)
                .overlay {
                    if let night = morning {
                        MorningOverlay { finishMorning(night) }
                            .transition(.opacity)
                    } else if let away {
                        AwayOverlay(summary: away, unit: store.unit,
                                    name: Following.people.count > 1 ? snapshot.patientName : nil) { finishAway() }
                            .transition(.opacity)
                    } else if let cheer {
                        DayEndBurst(cheer: cheer) { finishCheer(cheer) }
                            .transition(.opacity)
                    } else if tourPending {
                        TourOverlay { withAnimation(.easeOut(duration: 0.3)) { tourPending = false } }
                            .transition(.opacity)
                    }
                }
                .toolbar(morning == nil && away == nil && cheer == nil && !tourPending ? .automatic : .hidden, for: .navigationBar)
                #if DEBUG
                // TOUR_DEMO=1: show the first-run tour; TOUR_DEMO=2 or 3 opens on that card.
                // Scripted launches (LLU_EMAIL set) without it never show it: an
                // earlier TOUR_DEMO run would otherwise leave it pending.
                .onAppear {
                    let env = ProcessInfo.processInfo.environment
                    if env["TOUR_DEMO"] != nil { tourPending = true } else if env["LLU_EMAIL"] != nil { tourPending = false }
                }
                #endif
                .onAppear {
                    noteAway(launch: true)
                    checkMorning(snapshot)
                }
                .onChange(of: snapshot.current.date) { _, _ in checkMorning(snapshot) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        noteAway(launch: false)
                        checkMorning(snapshot)
                    } else if away == nil {
                        UserDefaults.standard.set(Date.now, forKey: AwaySummary.lastSeenKey)
                    }
                }
            } else if (store.isLoading && store.errorMessage == nil) || Self.loadingDemo {
                LoadingHero()
            } else {
                // Scrolls when the message is too long for a small watch or large text.
                ViewThatFits(in: .vertical) {
                    noData
                    ScrollView { noData }
                }
            }
        }
        .toolbar {
            // Wrist down: only the clock and the reading stay lit.
            if !wristDown {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(destination: SettingsView()) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
        }
    }
}

extension DashboardView {
    /// No reading to show: why, and what to do. Stays up during the check each
    /// minute, so the message can be read.
    private var noData: some View {
        VStack(spacing: 8) {
            Image(systemName: "drop.degreesign").font(.largeTitle).foregroundStyle(.secondary)
            Text(store.errorMessage ?? L("No data yet"))
                .font(.footnote)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let problem = store.connectionProblem, problem.needsUser {
                NavigationLink(problem.shortText) { ConnectionProblemView(problem: problem) }
            } else {
                Button {
                    Task { await store.refresh(force: true) }
                } label: {
                    if store.isLoading { ProgressView() } else { Text("Retry") }
                }
                .disabled(store.isLoading)
            }
        }
    }

    private func checkMorning(_ snapshot: GlucoseSnapshot) {
        defer {
            if morning != nil { awayFrom = nil } else { checkAway(snapshot) }
            if morning == nil && away == nil { checkCheer(snapshot) }
        }
        guard morning == nil, morningEnabled else { return }
        let (start, end) = NightSummary.hours
        guard let night = MorningCard.due(now: .now, start: start, end: end,
                                          lastShown: UserDefaults.standard.string(forKey: MorningCard.shownKey),
                                          sleeps: SleepLog.sleeps),
              NightSummary.report(store.timeline, night: night,
                                  low: snapshot.targetLow, high: snapshot.targetHigh) != nil else { return }
        page = 0
        morning = night
    }

    /// On opening (or raising the wrist), remember when the app was last seen
    /// if that was long enough ago; the summary waits for fresh readings.
    private func noteAway(launch: Bool) {
        var lastSeen = UserDefaults.standard.object(forKey: AwaySummary.lastSeenKey) as? Date
        #if DEBUG
        // AWAY_DEMO=1: as if the app was last open 6 hours ago.
        if launch, ProcessInfo.processInfo.environment["AWAY_DEMO"] == "1" { lastSeen = .now.addingTimeInterval(-6 * 3600) }
        #endif
        if let lastSeen, Date.now.timeIntervalSince(lastSeen) >= AwaySummary.minimumAway { awayFrom = lastSeen }
        UserDefaults.standard.set(Date.now, forKey: AwaySummary.lastSeenKey)
    }

    private func checkAway(_ snapshot: GlucoseSnapshot) {
        guard away == nil, cheer == nil, let from = awayFrom else { return }
        guard awayEnabled else { awayFrom = nil; return }
        // Wait for this visit's readings, unless they're slow to come.
        guard !snapshot.isStale() || Date.now.timeIntervalSince(from) > 24 * 3600 else { return }
        awayFrom = nil
        guard let summary = AwaySummary(readings: store.timeline, events: store.events, lastSeen: from, now: .now,
                                        low: snapshot.targetLow, high: snapshot.targetHigh) else { return }
        page = 0
        withAnimation(.easeIn(duration: 0.3)) { away = summary }
    }

    private func finishAway() {
        UserDefaults.standard.set(Date.now, forKey: AwaySummary.lastSeenKey)
        withAnimation(.easeOut(duration: 0.4)) { away = nil }
        if let snapshot = store.snapshot { checkCheer(snapshot) }
    }

    private func finishMorning(_ night: DateInterval) {
        UserDefaults.standard.set(MorningCard.key(night), forKey: MorningCard.shownKey)
        withAnimation(.easeOut(duration: 0.4)) { morning = nil }
        if let snapshot = store.snapshot { checkCheer(snapshot) }
    }

    private func checkCheer(_ snapshot: GlucoseSnapshot) {
        guard away == nil else { return }
        var lastShown = UserDefaults.standard.string(forKey: DayEnd.shownKey)
        #if DEBUG
        // CHEER_DEMO=1: show it again on each launch.
        if ProcessInfo.processInfo.environment["CHEER_DEMO"] == "1", !cheerReplayed { lastShown = nil; cheerReplayed = true }
        #endif
        guard cheer == nil, cheerEnabled,
              let due = DayEnd.due(readings: store.timeline, low: snapshot.targetLow, high: snapshot.targetHigh,
                                   goal: store.rangeGoal, now: .now, lastShown: lastShown) else { return }
        page = 0
        withAnimation(.easeIn(duration: 0.3)) { cheer = DayEndCheer(day: due.day, reason: due.reason) }
    }

    private func finishCheer(_ done: DayEndCheer) {
        UserDefaults.standard.set(done.day, forKey: DayEnd.shownKey)
        withAnimation(.easeOut(duration: 0.4)) { cheer = nil }
    }
}

extension View {
    /// A dark capsule behind a pill on the glance style's solid colour.
    func glanceBacked(_ on: Bool) -> some View {
        background { if on { Capsule().fill(.black.opacity(0.8)) } }
    }
}

/// The app's one background family: a navy base, with the page's colour
/// glowing down from the top. Every page uses it, so moving between the main
/// screen, History, Settings and sign-in feels like one place.
struct AppBackground: View {
    var glow: Color? = nil

    static let navy = Color(red: 0.08, green: 0.10, blue: 0.19)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Self.navy, Color(red: 0.03, green: 0.04, blue: 0.08), .black],
                           startPoint: .top, endPoint: .bottom)
            if let glow {
                LinearGradient(stops: [.init(color: glow.opacity(0.45), location: 0),
                                       .init(color: glow.opacity(0.12), location: 0.45),
                                       .init(color: .clear, location: 0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

// MARK: - Page 1: hero gauge

struct HeroPage: View {
    /// How far the number keeps from the dial's edge: half the ring, the
    /// marker dot (as sized in GlucoseDial) and a small gap.
    static func numberInset(_ style: DialStyle) -> CGFloat {
        let line = style.lineWidth
        // The Gauge's ticks sit inside its stroke.
        return line / 2 + max(line + 5, 11) / 2 + 7 + (style == .gauge ? 6 : 0)
    }

    let snapshot: GlucoseSnapshot
    let unit: GlucoseUnit
    let error: String?
    let offline: Bool
    var minutesToLow: Int?
    var minutesToHigh: Int?
    var dialStyle: DialStyle = .ring
    /// Tapping the dial (or a double tap) calls this; nil leaves the dial inert.
    var openChart: (() -> Void)? = nil
    @EnvironmentObject private var closeWatch: CloseWatch
    @EnvironmentObject private var store: GlucoseStore
    /// True on the always-on display with the wrist down.
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    /// The new sensor's first readings just arrived.
    @State private var sensorReady = false
    /// Bumped when the reading gets back into range: the dial glows.
    @State private var backPulse = 0
    /// Drawn width of the dial, so small dials can leave the unit label out.
    @State private var dialSide: CGFloat = 200
    @Environment(\.nightRedOnly) private var nightRedOnly
    @State private var backFrom: GlucoseRange = .high
    /// Bumped on each new reading: the plain styles (no dial marker to ripple) pulse the number.
    @State private var readingPulse = 0
    @State private var speedDial = false
    /// Bumped on each new reading: a ring spreads out from the number, on every style.
    @State private var rippleTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var dimmed: Bool {
        #if DEBUG
        // AMBIENT_DEMO=1 shows the wrist-down layout in the simulator.
        if ProcessInfo.processInfo.environment["AMBIENT_DEMO"] == "1" { return true }
        #endif
        return luminanceReduced
    }

    var body: some View {
        // Always-on updates at most once a minute anyway.
        TimelineView(.periodic(from: .now, by: dimmed ? 60 : 15)) { context in
            let stale = snapshot.isStale(at: context.date)
            // Red only turns everything monochrome: white ink stays the brightest red.
            let tint = stale ? Color.gray : nightRedOnly ? .white : snapshot.range.color

            if dimmed {
                AmbientHero(snapshot: snapshot, unit: unit, now: context.date, stale: stale, tint: tint,
                            recent: store.timeline.filter { $0.date >= snapshot.current.date.addingTimeInterval(-3600) },
                            deltaText: deltaText, minutesToLow: minutesToLow, minutesToHigh: minutesToHigh,
                            recheckAt: store.treatment?.recheckAt,
                            today: GlucoseStats.bucketed(store.timeline.filter {
                                $0.date >= Calendar.current.startOfDay(for: context.date)
                            }),
                            warmup: WarmupHero.shows(snapshot, now: context.date) ? snapshot.sensor : nil)
                    .containerBackground(Color.black.gradient, for: .tabView)
            } else if let sensor = snapshot.sensor, WarmupHero.shows(snapshot, now: context.date) {
                WarmupHero(sensor: sensor, snapshot: snapshot, unit: unit, now: context.date)
            } else if UrgentLowHero.shows(snapshot, treated: store.treatment != nil, now: context.date) {
                UrgentLowHero(snapshot: snapshot, unit: unit, deltaText: deltaText)
            } else {
            let glance = dialStyle == .glance
            // On the glance style's solid colour, text goes dark.
            let ink: Color = glance ? .black : tint
            // The bottom row shows the close-watch pill only when nothing outranks it;
            // then the header's eye would just repeat it.
            let closeWatchPill = closeWatch.endsAt.map { $0 > context.date } == true
                && store.treatment == nil
                && !(!stale && snapshot.current.mgdl < snapshot.targetLow)
                && StatusNotice.current(snapshot: snapshot, error: error, offline: offline,
                                        minutesToLow: minutesToLow, minutesToHigh: minutesToHigh,
                                        problem: store.connectionProblem,
                                        now: context.date) == nil
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    let name = Text(snapshot.patientName.isEmpty ? L("Glucose") : snapshot.patientName)
                        .scaledFont(size: 16, weight: .bold, design: .rounded)
                        .foregroundStyle(glance ? .black : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if store.followed.count > 1 {
                        // Following several people: the name opens everyone's readings.
                        NavigationLink(destination: FollowingView()) { name }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows everyone you follow")
                    } else {
                        name
                    }
                    Text(stale ? L("STALE") : snapshot.range.label)
                        .scaledFont(size: 9, weight: .heavy, design: .rounded)
                        .lineLimit(1)
                        .fixedSize() // one line; the name gives way instead
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .pillSurface(glance ? .black.opacity(0.85) : tint.opacity(0.22))
                        .foregroundStyle(stale ? .orange : tint)
                    if let heart = store.heartRate, LowHeartRate.latest([heart], now: context.date) != nil {
                        // During a low the heart's own signal matters more than sensor life.
                        HeartPill(sample: heart, now: context.date)
                            .padding(glance ? 2 : 0)
                            .background(Capsule().fill(.black.opacity(glance ? 0.85 : 0)))
                    } else if let sensor = snapshot.sensor {
                        SensorLifeRing(sensor: sensor, now: context.date)
                            .padding(glance ? 2 : 0)
                            .background(Circle().fill(.black.opacity(glance ? 0.85 : 0)))
                    }
                    if closeWatch.isActive && !closeWatchPill {
                        Image(systemName: "eye.fill")
                            .scaledFont(size: 10, weight: .bold)
                            .foregroundStyle(.cyan)
                            .accessibilityLabel("Close watch on")
                    }
                }
                // Clear of the page dots on the right edge: the name shrinks instead.
                .padding(.leading, 12)
                .padding(.trailing, 16)
                .padding(.bottom, glance ? 0 : RingsCard.narrow ? 4 : 12)

                // The recheck countdown lives on the dial (not for the plain number style).
                let plain = dialStyle == .number || glance
                let ringTreatment = plain ? nil : store.treatment
                DialBox(fixed: !plain) { ZStack {
                    if !plain {
                        // Under the dial, so the markers stay on top of the stream.
                        if !stale, ringTreatment == nil {
                            // Behind everything; the low tide takes over while treating.
                            LiquidDial(mgdl: snapshot.current.mgdl, tint: tint, readingTick: rippleTick)
                                .padding(dialStyle.lineWidth + 6)
                        }
                        if !stale {
                            DialFlow(mgdl: snapshot.current.mgdl, trend: snapshot.current.trend,
                                     lineWidth: dialStyle.lineWidth)
                        }
                        GlucoseDial(snapshot: snapshot, tint: tint, style: dialStyle, stale: stale,
                                    recent: snapshot.history.filter {
                                        $0.date >= snapshot.current.date.addingTimeInterval(-GlucoseDial.tailWindow)
                                    },
                                    ahead: Forecast.path(current: snapshot.current, recent: Array(store.timeline.suffix(60)),
                                                         now: context.date)?.last?.mgdl,
                                    unit: unit)
                            // Old news while readings are missing: faded, so the gap reads first.
                            .opacity(stale ? 0.35 : 1)
                            // A streak of light across the dial on getting back into range.
                            .shimmerSweep(trigger: backPulse, delay: 0.3, duration: 1.1, width: 0.22)
                    }
                    if !plain && ringTreatment == nil && !stale {
                        NextReadingTick(snapshot: snapshot, style: dialStyle, now: context.date)
                    }
                    if let ringTreatment, let level = LowTide.level(ringTreatment, timeline: store.timeline, snapshot: snapshot) {
                        // Fills from the bottom as the reading climbs back toward the low limit.
                        LowTide(level: level)
                            .padding(dialStyle.lineWidth + 6)
                    }
                    if let ringTreatment {
                        RecheckRing(treatment: ringTreatment, now: context.date)
                    }
                    if !plain {
                        BackInRangeGlow(trigger: backPulse, from: backFrom.color,
                                        lineWidth: dialStyle.lineWidth)
                    }
                    if !stale {
                        // On the glance style's solid colour, a dark ring.
                        ReadingRipple(trigger: rippleTick, tint: glance ? .black.opacity(0.45) : tint,
                                      delay: plain ? 0.1 : 0.45)
                    }

                    let numberText = unit.format(snapshot.current.mgdl)
                    let inset = plain ? 16 : HeroPage.numberInset(dialStyle) + (ringTreatment != nil ? 3 : 0)
                    let outer: CGFloat = plain ? 0 : ringTreatment != nil ? 11 : 4
                    let designed: CGFloat = glance ? 76 : dialStyle == .number ? 64 : dialStyle == .bold ? 31
                        : (RingsCard.narrow && ringTreatment != nil) ? 27 : 38
                    let room = DialNumber.room(plain: plain, dialSide: dialSide, outer: outer, inset: inset)
                    VStack(spacing: 0) {
                        if stale {
                            // The gap is the news: how long without data, large; the
                            // last value small and struck through above it.
                            let gap = ReadingAge.outage(context.date.timeIntervalSince(snapshot.current.date))
                            Text(numberText)
                                .scaledFont(size: DialNumber.size(designed: designed * 0.5, text: numberText, width: room),
                                            weight: .bold, design: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(glance ? AnyShapeStyle(.black.opacity(0.55)) : AnyShapeStyle(.gray))
                                .strikethrough(true, color: glance ? .black.opacity(0.55) : .gray)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                            Text(gap)
                                .scaledFont(size: DialNumber.size(designed: designed * 0.8, text: gap, width: room),
                                            weight: .heavy, design: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(glance ? AnyShapeStyle(.black) : AnyShapeStyle(Color.orange.gradient))
                                .lineLimit(1)
                                .minimumScaleFactor(0.4)
                            if dialSide >= 88 || plain {
                                Text("without data")
                                    .scaledFont(size: 10, weight: .semibold, design: .rounded)
                                    .foregroundStyle(glance ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(Color.orange.opacity(0.8)))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        } else {
                        Text(numberText)
                            .scaledFont(size: DialNumber.size(designed: designed, text: numberText, width: room),
                                        weight: .heavy, design: .rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: snapshot.current.mgdl))
                            .keyframeAnimator(initialValue: 1.0, trigger: readingPulse) { view, scale in
                                view.scaleEffect(scale)
                            } keyframes: { _ in
                                SpringKeyframe(1.06, duration: 0.2)
                                SpringKeyframe(1.0, duration: 0.5)
                            }
                            .foregroundStyle(glance ? AnyShapeStyle(.black) : stale ? AnyShapeStyle(.gray) : AnyShapeStyle(tint.gradient))
                            .strikethrough(stale, color: glance ? .black : .gray)
                            .minimumScaleFactor(0.3)
                            .lineLimit(1)

                        }
                        if let ringTreatment {
                            RecheckBadge(recheckAt: ringTreatment.recheckAt, now: context.date)
                        } else if !stale && !glance && dialSide >= 88 && snapshot.current.mgdl >= 75 {
                            // Left out on small dials (40 mm, or squeezed by a banner), and
                            // for lows, whose marker sits just left of where it would be.
                            Text(unit.label)
                                .scaledFont(size: 10, weight: .medium, design: .rounded)
                                .foregroundStyle(glance ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    // Keep the text inside the path of the marker dots (line/2 + dot +
                    // a gap from the edge), so on small dials the number shrinks
                    // instead of running under a dot.
                    .padding(.horizontal, inset)
                    .offset(y: dialSide >= 88 ? 4 : 0)
                    .animation(.snappy, value: snapshot.current.mgdl)
                } }
                // The recheck ring sits 9 pt outside the dial, and the forecast arc
                // up to line/2 + 5 pt: keep them off the header and the trend line.
                .padding(.horizontal, plain ? 0 : ringTreatment != nil ? 11 : 4)
                .padding(.top, plain ? 0 : ringTreatment != nil ? 11 : 4)
                .padding(.bottom, plain ? 0 : ringTreatment != nil ? 11
                         : dialStyle.lineWidth / 2 + 6)
                // Square, so the number is sized to the ring even when the banners
                // below squeeze the ring smaller than the page is wide.
                .aspectRatio(plain ? nil : 1, contentMode: .fit)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side in
                    // Ignore sub-point jitter so a measurement can't keep re-triggering layout.
                    if abs(side - dialSide) >= 1 { dialSide = side }
                }
                // Tapping the dial, or a double tap, opens the chart.
                .modifier(HeroTap(action: openChart))
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: ringTreatment == nil ? .ignore : .contain)
                .accessibilityLabel(Spoken.reading(snapshot, unit: unit, now: context.date))
                .accessibilityValue(stale ? "" : deltaText)
                .accessibilityAddTraits(openChart == nil ? .updatesFrequently : [.updatesFrequently, .isButton])
                .accessibilityHint(openChart == nil ? "" : "Opens the chart")
                .accessibilityAction(named: "Show speed") { if !stale { speedDial = true } }

                // The fullest version that fits whole, dropping "mg/dL" and then the
                // arrow, rather than cutting words off with "…". Kept clear of the
                // screen's rounded corners: with no banner below, this row sits at
                // the bottom edge, where the corners cut its ends off.
                let rate = stale ? nil : RateCheck.rate(current: snapshot.current, recent: Array(store.timeline.suffix(30)))
                let row = { (showUnit: Bool, showArrow: Bool, size: CGFloat) in
                    HeroStatusRow(snapshot: snapshot, stale: stale, glance: glance, ink: ink, deltaText: deltaText,
                                  unitLabel: unit.label, rate: rate, showUnit: showUnit, showArrow: showArrow, size: size)
                }
                // Tap the change for the speed dial.
                Button { speedDial = true } label: {
                    ViewThatFits(in: .horizontal) {
                        row(glance, true, 12).fixedSize()
                        row(false, true, 12).fixedSize()
                        // The trend arrow matters more than the text size.
                        row(false, true, 10).fixedSize()
                        row(false, false, 10).fixedSize()
                        row(false, false, 10).minimumScaleFactor(0.7)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(stale)
                .padding(.horizontal, 14)
                // Read as part of the reading above.
                .accessibilityHidden(true)
                .sheet(isPresented: $speedDial) {
                    NavigationStack { SpeedDialView() }
                }

                let insulin = store.onBoardEnabled ? store.insulinOnBoard(at: context.date) : 0
                let carbs = store.onBoardEnabled ? store.carbsOnBoard(at: context.date) : 0
                let onBoard = insulin >= 0.05 || carbs >= 1
                // One row only, so the dial keeps its size. On board stays visible next
                // to a banner, since insulin on board matters most when a low is coming.
                // The bottom row, whichever it is: kept inside the screen's rounded
                // corners, so a long notice switches to its short form instead of
                // being cut, and pills line up with the status row above.
                Group {
                    if let treatment = store.treatment {
                        // The climb back: actual readings against a rough expected path.
                        // Without the dial ring, the countdown (tap to undo) sits in its corner.
                        HStack(spacing: 4) {
                            RecoveryChart(treatment: treatment, readings: store.timeline,
                                          carbs: treatmentCarbs(treatment), low: snapshot.targetLow,
                                          now: context.date)
                                .overlay(alignment: .topTrailing) {
                                    if ringTreatment == nil {
                                        RecheckBadge(recheckAt: treatment.recheckAt, now: context.date)
                                            .padding(.horizontal, 5)
                                            .background(Capsule().fill(.black.opacity(0.7)))
                                            .padding(2)
                                    }
                                }
                            if onBoard { OnBoardPill(insulin: insulin, carbs: carbs, compact: true).glanceBacked(glance) }
                        }
                        .frame(height: RingsCard.narrow ? 24 : 28) // short, so the dial keeps its size
                    } else if store.treatment == nil, !stale, snapshot.current.mgdl < snapshot.targetLow {
                        TreatButton(inverted: glance)
                            .padding(.horizontal, 2)
                    } else if let notice = StatusNotice.current(snapshot: snapshot, error: error, offline: offline,
                                                            minutesToLow: minutesToLow, minutesToHigh: minutesToHigh,
                                                            problem: store.connectionProblem,
                                                            now: context.date) {
                        // Free-form errors have no short form: they keep the row to themselves.
                        let share = onBoard && notice.shortText != nil
                        HStack(spacing: 4) {
                            if let problem = notice.problem {
                                NavigationLink(destination: ConnectionProblemView(problem: problem)) {
                                    StatusBanner(notice: notice, compact: share).glanceBacked(glance)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows what to do")
                            } else if notice.signal {
                                NavigationLink(destination: SignalHelpView()) {
                                    StatusBanner(notice: notice, compact: share).glanceBacked(glance)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Shows what to check")
                            } else {
                                StatusBanner(notice: notice, compact: share).glanceBacked(glance)
                            }
                            if share { OnBoardPill(insulin: insulin, carbs: carbs, compact: true).glanceBacked(glance) }
                        }
                    } else if let endsAt = closeWatch.endsAt, endsAt > context.date {
                        HStack(spacing: 4) {
                            CloseWatchPill(endsAt: endsAt).glanceBacked(glance)
                            if onBoard { OnBoardPill(insulin: insulin, carbs: carbs, compact: true).glanceBacked(glance) }
                        }
                    } else if onBoard {
                        OnBoardBars(insulin: insulin, carbs: carbs, now: context.date)
                            .padding(glance ? 5 : 0)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(glance ? 0.8 : 0)))
                    }
                }
                .padding(.horizontal, 14)
            }
            // The bottom safe area is mostly empty on the hero; let the dial grow into it.
            .padding(.bottom, 6)
            .ignoresSafeArea(.container, edges: .bottom)
            .modifier(HeroBackground(tint: tint, glance: glance, now: context.date,
                                        trend: snapshot.isStale(at: context.date) ? .unknown : snapshot.current.trend))
            .overlay {
                FrostOverlay(strength: !stale && !nightRedOnly
                             ? RangeWeather.frost(snapshot.current.mgdl, low: snapshot.targetLow) : 0)
            }
            .background {
                HeatOverlay(strength: !stale && !nightRedOnly
                            ? RangeWeather.heat(snapshot.current.mgdl, high: snapshot.targetHigh) : 0)
            }
            // Melts or cools off when back in range.
            .animation(.easeOut(duration: 1.6), value: stale ? 0 : snapshot.current.mgdl)
            .overlay {
                if sensorReady {
                    SensorReadyBurst { withAnimation(.easeOut(duration: 0.5)) { sensorReady = false } }
                        .transition(.opacity)
                }
            }
            }
        }
        .onAppear {
            checkSensorReady()
            checkBackInRange()
        }
        #if DEBUG
        // RIPPLE_DEMO=1 replays the new-reading ripple every 3 seconds.
        .task {
            guard ProcessInfo.processInfo.environment["RIPPLE_DEMO"] == "1" else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                rippleTick += 1
            }
        }
        #endif
        .onChange(of: snapshot.current.date) { old, new in
            checkSensorReady()
            checkBackInRange()
            guard new > old, !dimmed, !reduceMotion else { return }
            rippleTick += 1
            if dialStyle == .number || dialStyle == .glance { readingPulse += 1 }
        }
    }

    /// Glow and a gentle tap when the reading gets back into range after a
    /// real stretch out of it.
    private func checkBackInRange() {
        guard !dimmed, let left = BackInRangeMoment.due(snapshot, timeline: store.timeline) else { return }
        backFrom = left
        // Let the needle settle first.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            backPulse += 1
            Haptics.playBackInRange()
        }
    }

    private func checkSensorReady() {
        guard !dimmed, let sensor = snapshot.sensor,
              SensorReady.due(sensor, current: snapshot.current, now: .now,
                              shown: UserDefaults.standard.string(forKey: SensorReady.shownKey)) else { return }
        UserDefaults.standard.set(SensorReady.id(sensor), forKey: SensorReady.shownKey)
        sensorReady = true
    }

    private func treatmentCarbs(_ t: LowTreatment.Active) -> Double {
        store.events.first { $0.id == t.eventId }?.amount ?? store.treatmentCarbs
    }

    private var deltaText: String {
        guard let delta = snapshot.delta else { return snapshot.current.trend.word }
        let value = unit.convert(abs(delta.mgdl))
        let sign = delta.mgdl >= 0 ? "+" : "−"
        let number = unit == .mgdl ? String(Int(value.rounded())) : String(format: "%.1f", locale: .current, value)
        return "\(sign)\(number) / " + L("\(delta.minutes)m")
    }
}

/// Trend arrow that drifts a couple of points in the direction it points. With
/// a measured rate it tilts to match it, rather than to one of five steps.
struct TrendArrow: View {
    let trend: Trend
    /// mg/dL per minute.
    var rate: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var angle: Angle {
        rate.map { .degrees(TrendNeedle.degrees(rate: $0)) } ?? trend.angle
    }

    private var still: Bool {
        if let rate { return abs(rate) < TrendNeedle.steady }
        return trend == .stable || trend == .unknown
    }

    var body: some View {
        let arrow = Image(systemName: "arrow.right")
            .rotationEffect(angle)
            .animation(reduceMotion ? nil : .spring(response: 0.8, dampingFraction: 0.6), value: angle)
        if reduceMotion || still {
            arrow
        } else {
            let r = angle.radians
            arrow.phaseAnimator([0.0, 1.0]) { view, phase in
                view.offset(x: cos(r) * 2.5 * phase, y: sin(r) * 2.5 * phase)
            } animation: { phase in phase == 1 ? .easeOut(duration: 0.9) : .easeIn(duration: 0.6) }
        }
    }
}

/// Wrist-down layout: no animation, no seconds, dim colours, mostly black pixels.
struct AmbientHero: View {
    let snapshot: GlucoseSnapshot
    let unit: GlucoseUnit
    let now: Date
    let stale: Bool
    let tint: Color
    /// The last hour, drawn as a faint line under the dial.
    var recent: [GlucoseReading] = []
    /// "+3 / 5m", as on the awake screen.
    var deltaText: String = ""
    var minutesToLow: Int? = nil
    var minutesToHigh: Int? = nil
    var recheckAt: Date? = nil
    /// Today's readings, for the time-in-range bar.
    var today: [GlucoseReading] = []
    /// A new sensor warming up: its countdown replaces the old sensor's last reading.
    var warmup: SensorInfo? = nil
    /// Measured dial width; the number is sized from it so it never
    /// gets cut to "1…" on the smallest watches.
    @State private var dialSide: CGFloat = 150

    var body: some View {
        let minutes = max(0, Int(now.timeIntervalSince(snapshot.current.date) / 60))
        let ink = stale ? Color.gray : tint
        let numberSize = min(46, max(24, dialSide * 0.36))
        let urgent = warmup == nil && !stale && recheckAt == nil && snapshot.current.mgdl < AlertManager.urgentLowMgdl
        VStack(spacing: 3) {
            if let warmup {
                warmupDial(warmup, numberSize: numberSize)
            } else {
            DialBox(fixed: true) { ZStack {
                AmbientDial(snapshot: snapshot, tint: ink, stale: stale)
                VStack(spacing: 0) {
                    Text(stale ? L("NO SIGNAL") : urgent ? L("URGENT LOW") : snapshot.range.label)
                        .scaledFont(size: 9, weight: urgent ? .black : .bold, design: .rounded)
                        .tracking(1)
                        .foregroundStyle(stale ? Color.orange.opacity(0.6) : ink.opacity(urgent ? 0.95 : 0.6))
                    HStack(alignment: .center, spacing: 3) {
                        Text(unit.format(snapshot.current.mgdl))
                            .scaledFont(size: numberSize, weight: .regular, design: .rounded)
                            .monospacedDigit()
                            .strikethrough(stale, color: .gray)
                            // Shrink the number rather than cut it to "1…"
                            // when the dial is small (40/42 mm).
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .layoutPriority(1)
                        if !stale {
                            Image(systemName: "arrow.right")
                                .scaledFont(size: 18, weight: .regular)
                                .rotationEffect(snapshot.current.trend.angle)
                        }
                    }
                    .foregroundStyle(ink.opacity(0.8))
                    if !stale && !deltaText.isEmpty {
                        Text(deltaText)
                            .scaledFont(size: 11, weight: .medium, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14)
            } }
            .aspectRatio(1, contentMode: .fit)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side in
                if abs(side - dialSide) >= 1 { dialSide = side }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 30)
            }

            // While readings are missing too, greyed: where it was heading before the gap.
            if recent.count >= 3 && warmup == nil {
                HStack(spacing: 4) {
                    Text("1h")
                        .scaledFont(size: 9, weight: .semibold, design: .rounded)
                        .foregroundStyle(.white.opacity(0.35))
                    AmbientSparkline(points: recent, snapshot: snapshot, tint: stale ? .gray : tint)
                        .opacity(stale ? 0.6 : 1)
                }
                .frame(height: 22)
                .padding(.horizontal, 20)
            }

            statusLine(minutes: minutes, urgent: urgent)
                .scaledFont(size: 13, weight: .medium, design: .rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // Inside the rounded corners, so a long line shrinks instead of touching the edge.
                .padding(.horizontal, 14)

            if let share = todayShares {
                AmbientRangeBar(shares: share)
                    .padding(.horizontal, 34)
            }
        }
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(warmup.map { L("New sensor warming up, \(SensorInfo.format(max(0, $0.warmupEnds.timeIntervalSince(now)))) left") }
                            ?? Spoken.reading(snapshot, unit: unit, now: now))
    }

    /// Warm-up, wrist down: a thin progress ring and the countdown, no old reading.
    private func warmupDial(_ sensor: SensorInfo, numberSize: CGFloat) -> some View {
        let progress = sensor.warmupProgress(at: now) ?? 1
        let left = max(0, sensor.warmupEnds.timeIntervalSince(now))
        return DialBox(fixed: true) { ZStack {
            Circle().stroke(.white.opacity(0.14), lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.yellow.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("WARMING UP")
                    .scaledFont(size: 9, weight: .bold, design: .rounded)
                    .tracking(1)
                    .foregroundStyle(Color.yellow.opacity(0.6))
                Text(SensorInfo.format(left))
                    .scaledFont(size: numberSize * 0.75, weight: .regular, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(Color.yellow.opacity(0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 14)
        }
        .padding(3.5) }
        .aspectRatio(1, contentMode: .fit)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side in
            if abs(side - dialSide) >= 1 { dialSide = side }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 30)
    }

    /// One line: the most pressing thing first, otherwise how old the reading is.
    @ViewBuilder private func statusLine(minutes: Int, urgent: Bool) -> some View {
        let age = minutes == 0 ? L("Now") : L("\(minutes) min ago")
        if let warmup {
            Text("New sensor · ready \(warmup.warmupEnds.formatted(date: .omitted, time: .shortened))")
                .foregroundStyle(.white.opacity(0.45))
        } else if urgent {
            Label("Treat now", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(GlucoseRange.low.color.opacity(0.9))
        } else if let recheckAt {
            let left = Int((recheckAt.timeIntervalSince(now) / 60).rounded(.up))
            Label(left > 0 ? "Recheck in \(left) min" : "Recheck now", systemImage: "timer")
                .foregroundStyle(GlucoseRange.low.color.opacity(0.75))
        } else if let minutesToLow, !stale {
            Label("Low in ~\(minutesToLow) min", systemImage: "arrow.down.right")
                .foregroundStyle(GlucoseRange.low.color.opacity(0.75))
        } else if let minutesToHigh, !stale {
            Label("High in ~\(minutesToHigh) min", systemImage: "arrow.up.right")
                .foregroundStyle(GlucoseRange.high.color.opacity(0.75))
        } else {
            switch SignalCheck.state(snapshot, now: now) {
            case .ok:
                Text(age).foregroundStyle(.white.opacity(0.45))
            case .late(let m, _):
                Label("Late · \(m) min", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .foregroundStyle(.yellow.opacity(0.7))
            case .lost(let m, let phoneSide):
                Label(phoneSide ? "No sensor signal · \(m)m" : "No new readings · \(m)m",
                      systemImage: "antenna.radiowaves.left.and.right.slash")
                    .foregroundStyle(.orange.opacity(0.7))
            }
        }
    }

    /// Low / in range / high shares since midnight; nil with too little data.
    private var todayShares: [GlucoseRange: Double]? {
        guard today.count >= 4 else { return nil }
        var counts: [GlucoseRange: Int] = [:]
        for r in today { counts[snapshot.range(of: r), default: 0] += 1 }
        let n = Double(today.count)
        return counts.mapValues { Double($0) / n }
    }
}

/// Thin outline of the awake dial: track, target band and a small marker.
/// Few lit pixels, no glow or gradients.
struct AmbientDial: View {
    let snapshot: GlucoseSnapshot
    let tint: Color
    var stale = false

    private let minValue = 40.0
    private let maxValue = 300.0
    private let sweep = 0.75
    private let line: CGFloat = 2

    private func fraction(_ mgdl: Double) -> Double {
        min(max((mgdl - minValue) / (maxValue - minValue), 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = (size - 7) / 2
            let value = fraction(snapshot.current.mgdl)
            ZStack {
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(.white.opacity(0.14), style: StrokeStyle(lineWidth: line, lineCap: .round))
                Circle()
                    .trim(from: fraction(snapshot.targetLow) * sweep, to: fraction(snapshot.targetHigh) * sweep)
                    .stroke(GlucoseRange.inRange.color.opacity(0.35), style: StrokeStyle(lineWidth: line, lineCap: .butt))
            }
            .padding(3.5)
            .rotationEffect(.degrees(135))
            .overlay {
                if !stale {
                    Circle()
                        .fill(tint.opacity(0.85))
                        .frame(width: 7, height: 7)
                        .offset(x: radius)
                        .rotationEffect(.degrees(135 + value * 270))
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// Today's time in range as one dim segmented line, with the in-range share.
struct AmbientRangeBar: View {
    let shares: [GlucoseRange: Double]

    var body: some View {
        let inRange = shares[.inRange] ?? 0
        HStack(spacing: 5) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach([GlucoseRange.low, .inRange, .high], id: \.self) { band in
                        let share = shares[band] ?? 0
                        if share > 0 {
                            Capsule()
                                .fill(band.color.opacity(0.5))
                                .frame(width: max(2, (geo.size.width - 2) * share))
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 3)
            Text("\(Int((inRange * 100).rounded()))%")
                .scaledFont(size: 9, weight: .semibold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.4))
                .fixedSize()
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

/// Thin, dim line of the last hour for the always-on screen: few lit pixels,
/// no fill, no axes. The dotted rules mark the target range; a dot marks now.
struct AmbientSparkline: View {
    let points: [GlucoseReading]
    let snapshot: GlucoseSnapshot
    let tint: Color

    var body: some View {
        let values = points.map(\.mgdl)
        // Scaled to the readings (with a little room), so small moves show.
        // The target rules are drawn only when they fall inside.
        let lo = values.min() ?? snapshot.current.mgdl
        let hi = values.max() ?? snapshot.current.mgdl
        let pad = max(8, (hi - lo) * 0.2)
        let lower = lo - pad, upper = hi + pad
        Chart {
            ForEach([snapshot.targetLow, snapshot.targetHigh], id: \.self) { limit in
                if limit > lower && limit < upper {
                    RuleMark(y: .value("Limit", limit))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [1, 3]))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            ForEach(points, id: \.date) { r in
                LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .foregroundStyle(tint.opacity(0.55))
            }
            if let last = points.last {
                PointMark(x: .value("Time", last.date), y: .value("Glucose", last.mgdl))
                    .symbolSize(18)
                    .foregroundStyle(tint.opacity(0.85))
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: lower...upper)
        .accessibilityHidden(true)
    }
}

/// Fills the dial's bottom gap over the minutes until the next reading is due.
/// Turns yellow once a reading is late, so a stall shows at a glance.
struct NextReadingTick: View {
    let snapshot: GlucoseSnapshot
    let style: DialStyle
    let now: Date

    /// LibreLinkUp gets a new reading about every minute; the app shows one
    /// every few, so the arc runs over the "late" window.
    private var interval: TimeInterval { SignalCheck.lateAfter }

    var body: some View {
        // Steps once a second instead of a long implicit animation: that animation
        // also caught the dial's size change at launch and drew the tick mid-dial.
        TimelineView(.periodic(from: now, by: 1)) { tick in
            let age = max(0, tick.date.timeIntervalSince(snapshot.current.date))
            let progress = min(age / interval, 1)
            let late = SignalCheck.state(snapshot, now: tick.date) != .ok
            let dialLine = style.lineWidth
            // The dial's gap runs from 45° to 135° (clockwise from 3 o'clock).
            let start = 0.125 + 0.03, span = 0.25 - 0.06
            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height)
                ZStack {
                    Circle()
                        .trim(from: start, to: start + span)
                        .stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    Circle()
                        .trim(from: start, to: start + span * (late ? 1 : progress))
                        .stroke(late ? Color.yellow : .white.opacity(0.55),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                // Mirrored so it fills left to right.
                .scaleEffect(x: -1)
                .padding(dialLine / 2)
                .frame(width: size, height: size)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 270° dial from 40 to 300 mg/dL with the target band and a marker.
struct GlucoseDial: View {
    let snapshot: GlucoseSnapshot
    let tint: Color
    var style: DialStyle = .ring
    var stale = false
    /// Readings from the last half hour, drawn as a fading tail behind the marker.
    var recent: [GlucoseReading] = []
    /// Where the forecast puts the reading in half an hour: a hollow ghost marker.
    var ahead: Double? = nil
    /// The range limits written just inside the dial, at the band's edges.
    var limits = true
    var unit: GlucoseUnit = .mgdl

    static let tailWindow: TimeInterval = 30 * 60

    private let minValue = 40.0
    private let maxValue = 300.0
    private let sweep = 0.75
    private var lineWidth: CGFloat { style.lineWidth }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func fraction(_ mgdl: Double) -> Double {
        min(max((mgdl - minValue) / (maxValue - minValue), 0), 1)
    }

    /// Eases to each new reading with a slight settle, like a real gauge.
    private var needle: Animation {
        reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 1.1, dampingFraction: 0.62)
    }

    /// Start of the tail, as a dial fraction; nil when it would be too short to see.
    private var tailFrom: Double? {
        guard let oldest = recent.filter({ $0.date < snapshot.current.date }).min(by: { $0.date < $1.date }) else { return nil }
        let from = fraction(oldest.mgdl)
        return abs(from - fraction(snapshot.current.mgdl)) * 270 >= 4 ? from : nil
    }

    private func aheadColor(_ mgdl: Double) -> Color {
        GlucoseRange(mgdl, low: snapshot.targetLow, high: snapshot.targetHigh).color
    }

    /// Within 10 mg/dL inside a limit, or anywhere outside the range.
    private var nearLimit: Bool {
        let v = snapshot.current.mgdl
        return !stale && (v < snapshot.targetLow + 10 || v > snapshot.targetHigh - 10)
    }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = (size - lineWidth) / 2
            let value = fraction(snapshot.current.mgdl)
            let angle = Angle.degrees(135 + value * 270)

            ZStack {
                // Track
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                // Target band
                Circle()
                    .trim(from: fraction(snapshot.targetLow) * sweep, to: fraction(snapshot.targetHigh) * sweep)
                    .stroke(GlucoseRange.inRange.color.opacity(0.28), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                // Fill up to the value
                Circle()
                    .trim(from: 0, to: value * sweep)
                    .stroke(
                        AngularGradient(
                            colors: [tint.opacity(style == .bold ? 0.85 : 0.15), tint],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(value * 270)
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .animation(needle, value: value)
                // Comet tail: where the reading was over the last half hour.
                if !stale, let tail = tailFrom {
                    let lo = min(tail, value), hi = max(tail, value)
                    Circle()
                        .trim(from: lo * sweep, to: hi * sweep)
                        .stroke(
                            AngularGradient(
                                stops: value >= tail
                                    ? [.init(color: .white.opacity(0.12), location: lo * sweep),
                                       .init(color: .white.opacity(0.95), location: hi * sweep)]
                                    : [.init(color: .white.opacity(0.95), location: lo * sweep),
                                       .init(color: .white.opacity(0.12), location: hi * sweep)],
                                center: .center, angle: .zero),
                            style: StrokeStyle(lineWidth: max(lineWidth * 0.45, 3), lineCap: .round))
                        .animation(needle, value: value)
                        .allowsHitTesting(false)
                }
                // Path to the forecast: a thin dashed arc.
                if !stale, let ahead, abs(fraction(ahead) - value) * 270 >= 3 {
                    Circle()
                        .trim(from: min(fraction(ahead), value) * sweep, to: max(fraction(ahead), value) * sweep)
                        .stroke(aheadColor(ahead).opacity(0.8),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3]))
                        .padding(-lineWidth / 2 - 4)
                        .animation(needle, value: ahead)
                        .allowsHitTesting(false)
                }
                // Soft glow that breathes while the reading is close to a limit.
                if nearLimit && !reduceMotion {
                    Circle()
                        .trim(from: 0, to: sweep)
                        .stroke(tint, style: StrokeStyle(lineWidth: lineWidth + 6, lineCap: .round))
                        .blur(radius: 6)
                        .phaseAnimator([0.05, 0.45]) { glow, phase in
                            glow.opacity(phase)
                        } animation: { _ in .easeInOut(duration: 1.6) }
                        .allowsHitTesting(false)
                }
            }
            .rotationEffect(.degrees(135))
            .overlay {
                // Marker: rotated rather than offset, so it travels along the arc.
                let marker = max(lineWidth + 5, 11)
                ZStack {
                    if style == .gauge {
                        // A needle across the rim instead of a dot.
                        Capsule()
                            .fill(.white)
                            .frame(width: 20, height: 4)
                            .offset(x: -6)
                            .shadow(color: tint, radius: 5)
                    } else {
                        Circle()
                            .fill(.white)
                            .frame(width: marker, height: marker)
                            .shadow(color: tint, radius: 6)
                    }
                }
                .offset(x: radius)
                .rotationEffect(angle)
                .animation(needle, value: value)
            }
            .overlay {
                // Ghost marker where it's heading.
                if !stale, let ahead, abs(fraction(ahead) - value) * 270 >= 3 {
                    let marker = max(lineWidth + 5, 11) * 0.8
                    Circle()
                        .strokeBorder(aheadColor(ahead), lineWidth: 2)
                        .background(Circle().fill(.black.opacity(0.5)))
                        .frame(width: marker, height: marker)
                        .offset(x: radius)
                        .rotationEffect(.degrees(135 + fraction(ahead) * 270))
                        .animation(needle, value: ahead)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if style == .gauge {
                    GaugeTicks(radius: radius - lineWidth / 2 - 2, low: snapshot.targetLow, high: snapshot.targetHigh,
                               fraction: fraction)
                        .frame(width: size, height: size)
                        .opacity(stale ? 0.5 : 1)
                }
            }
            .overlay {
                if limits && !stale {
                    // A small pill on the stroke at each edge of the band: clear of
                    // the number however wide it gets.
                    ZStack {
                        ForEach([snapshot.targetLow, snapshot.targetHigh], id: \.self) { limit in
                            let a = (135 + fraction(limit) * 270) * Double.pi / 180
                            Text(unit.format(limit))
                                .scaledFont(size: 7, weight: .bold, design: .rounded)
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.8))
                                .fixedSize()
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(.black.opacity(0.75)))
                                .position(x: size / 2 + radius * cos(a), y: size / 2 + radius * sin(a))
                        }
                    }
                    .frame(width: size, height: size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Tick marks every 10 mg/dL inside the Gauge dial, longer every 50,
/// coloured by the range each one falls in.
private struct GaugeTicks: View {
    static let major: CGFloat = 7
    /// Inner edge of the dial's stroke.
    let radius: CGFloat
    let low: Double
    let high: Double
    let fraction: (Double) -> Double

    var body: some View {
        Canvas { gc, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            for value in stride(from: 40.0, through: 300.0, by: 10) {
                let major = value.truncatingRemainder(dividingBy: 50) == 0
                let length = major ? Self.major : 3.5
                let a = (135 + fraction(value) * 270) * Double.pi / 180
                let dx = cos(a), dy = sin(a)
                var tick = Path()
                tick.move(to: CGPoint(x: c.x + radius * dx, y: c.y + radius * dy))
                tick.addLine(to: CGPoint(x: c.x + (radius - length) * dx, y: c.y + (radius - length) * dy))
                let color = GlucoseRange(value, low: low, high: high).color
                gc.stroke(tick, with: .color(color.opacity(major ? 0.9 : 0.45)),
                          style: StrokeStyle(lineWidth: major ? 2 : 1.2, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}


/// Red / green / yellow down one stretch of line. A LineMark gradient spans
/// the line's own bounding box, so the colour changes sit relative to its
/// highest and lowest points.
/// The fill under one stretch of line: range colours by height, fading toward
/// the bottom. An AreaMark gradient spans from the chart floor to the top of the line.
func rangeAreaGradient(top: Double, bottom: Double, low: Double, high: Double) -> LinearGradient {
    let span = max(top - bottom, 0.001)
    let h = min(max((top - high) / span, 0), 1)
    let l = min(max((top - low) / span, 0), 1)
    func stop(_ color: Color, _ at: Double) -> Gradient.Stop {
        .init(color: color.opacity(0.42 * (1 - at) + 0.04), location: at)
    }
    return LinearGradient(stops: [stop(GlucoseRange.high.color, 0), stop(GlucoseRange.high.color, h),
                                  stop(GlucoseRange.inRange.color, h), stop(GlucoseRange.inRange.color, l),
                                  stop(GlucoseRange.low.color, l), stop(GlucoseRange.low.color, 1)],
                          startPoint: .top, endPoint: .bottom)
}

func rangeGradient(_ values: [Double], low: Double, high: Double) -> LinearGradient {
    let top = values.max() ?? high
    let bottom = values.min() ?? low
    let span = max(top - bottom, 0.001)
    let highStop = min(max((top - high) / span, 0), 1)
    let lowStop = min(max((top - low) / span, 0), 1)
    return LinearGradient(
        stops: [
            .init(color: GlucoseRange.high.color, location: 0),
            .init(color: GlucoseRange.high.color, location: highStop),
            .init(color: GlucoseRange.inRange.color, location: highStop),
            .init(color: GlucoseRange.inRange.color, location: lowStop),
            .init(color: GlucoseRange.low.color, location: lowStop),
            .init(color: GlucoseRange.low.color, location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Page 2: chart

struct ChartPage: View {
    static let flightLength: TimeInterval = 0.85
    @EnvironmentObject private var store: GlucoseStore
    let snapshot: GlucoseSnapshot
    /// Every stored reading, oldest first.
    let timeline: [GlucoseReading]
    let events: [LoggedEvent]
    let unit: GlucoseUnit
    /// Set when arriving from the main screen: the big number flies into the now point.
    var flight: Date? = nil
    @State private var hours = 3
    @State private var logging = false
    /// A just-logged entry dropping onto the chart; starts once the log sheet is gone.
    @State private var drop: EventDrop?
    /// Your usual range by time of day, from the 14 days before today.
    @State private var usual: TypicalBand.Band?
    /// Reading picked by tapping the chart; the Crown then moves it.
    @State private var selected: GlucoseReading?
    /// Right edge of the visible window; nil follows the latest reading.
    @State private var windowEnd: Date?
    @State private var crown = 0.0
    @FocusState private var crownFocused: Bool
    /// The chart's lean while the Crown scrubs it, in degrees; settles back to 0.
    /// The tapped episode's panel, growing out of its marker (screen point).
    @State private var panel: (episode: Episodes.Episode, point: CGPoint, open: Bool)?
    /// 0 → 1 as the curve draws in on each visit.
    @State private var reveal: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Live: up to the latest reading, or a just-logged entry if that's newer.
        let latestEvent = events.last(where: { $0.date <= .now })?.date ?? .distantPast
        let end = windowEnd ?? max(snapshot.current.date, latestEvent)
        let since = end.addingTimeInterval(-Double(hours) * 3600)
        let points = timeline.filter { $0.date >= since && $0.date <= end }
        let isLive = windowEnd == nil
        let low = unit.convert(snapshot.targetLow)
        let high = unit.convert(snapshot.targetHigh)
        let tint = snapshot.range.color
        // Where it's heading: only on the live view, before anything is selected.
        let forecast = isLive && selected == nil
            ? Forecast.path(current: snapshot.current, recent: Array(timeline.suffix(60))) ?? []
            : []
        // Yesterday over the same hours (and the forecast's half hour), moved
        // forward a day. Faint, and kept inside the axis rather than widening it.
        let day: TimeInterval = 86_400
        let chartEnd = forecast.last?.date ?? end
        let yesterday = timeline
            .filter { $0.date >= since.addingTimeInterval(-day) && $0.date <= chartEnd.addingTimeInterval(-day) }
            .map { GlucoseReading(mgdl: $0.mgdl, trend: .unknown, date: $0.date.addingTimeInterval(day)) }
        // The line's colours follow the history only; the axis also fits the forecast.
        let values = points.map { unit.convert($0.mgdl) }
        let fitted = values + forecast.map { unit.convert($0.mgdl) }
        let pad = unit == .mgdl ? 15.0 : 0.8
        let floor = min(fitted.min() ?? low, low) - pad
        let ceiling = max(fitted.max() ?? high, high) + pad
        // A sensor dropout breaks the line; a dashed bridge spans the gap.
        let segments = ReadingGaps.segments(points)
        let gaps = ReadingGaps.gaps(points)
        // Lows and highs in view, shaded, with a marker that opens the episode.
        let episodes = Episodes.find(points, low: snapshot.targetLow, high: snapshot.targetHigh, now: snapshot.current.date)
        let markerY = floor + (ceiling - floor) * 0.13
        // Insulin and carbs on board, as low curves along the bottom.
        let boardTop = (ceiling - floor) * 0.22
        let insulinCurve = store.onBoardEnabled ? ChartLayers.curve(from: since, to: end) { store.insulinOnBoard(at: $0) } : nil
        let carbCurve = store.onBoardEnabled ? ChartLayers.curve(from: since, to: end) { store.carbsOnBoard(at: $0) } : nil
        // Usual range for these hours; only on the live view, where "today" is what's compared.
        let usualPoints = isLive ? (usual?.points(from: since, to: end) ?? []) : []
        let insulinScale = max(insulinCurve?.map(\.value).max() ?? 0, 2)
        let carbScale = max(carbCurve?.map(\.value).max() ?? 0, 20)

        VStack(spacing: 6) {
            Chart {
                RectangleMark(yStart: .value("Low", low), yEnd: .value("High", high))
                    .foregroundStyle(GlucoseRange.inRange.color.opacity(0.10))

                RuleMark(y: .value("Low", low))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(GlucoseRange.low.color.opacity(0.6))
                RuleMark(y: .value("High", high))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(GlucoseRange.high.color.opacity(0.6))

                ForEach(usualPoints, id: \.date) { p in
                    AreaMark(x: .value("Time", p.date),
                             yStart: .value("Usual low", max(unit.convert(p.range.lowerBound), floor)),
                             yEnd: .value("Usual high", min(unit.convert(p.range.upperBound), ceiling)),
                             series: .value("Series", "usual"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(.white.opacity(0.07))
                }

                ForEach(episodes, id: \.start) { e in
                    RectangleMark(xStart: .value("From", e.start), xEnd: .value("To", e.end),
                                  yStart: .value("Bottom", floor), yEnd: .value("Top", ceiling))
                        .foregroundStyle(e.kind.color.opacity(0.09))
                }

                if let insulinCurve {
                    ForEach(insulinCurve, id: \.date) { p in
                        AreaMark(x: .value("Time", p.date),
                                 yStart: .value("Board floor", floor),
                                 yEnd: .value("Insulin on board", floor + p.value / insulinScale * boardTop),
                                 series: .value("Series", "insulin"))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LoggedEvent.Kind.insulin.color.opacity(0.28))
                    }
                }
                if let carbCurve {
                    ForEach(carbCurve, id: \.date) { p in
                        AreaMark(x: .value("Time", p.date),
                                 yStart: .value("Board floor", floor),
                                 yEnd: .value("Carbs on board", floor + p.value / carbScale * boardTop),
                                 series: .value("Series", "carbs"))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(LoggedEvent.Kind.meal.color.opacity(0.24))
                    }
                }

                ForEach(yesterday, id: \.date) { r in
                    LineMark(
                        x: .value("Time", r.date),
                        y: .value("Glucose", min(max(unit.convert(r.mgdl), floor), ceiling)),
                        series: .value("Series", "yesterday")
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .foregroundStyle(.white.opacity(0.24))
                }

                // The last hour glows softly, brightening toward now, so the
                // latest stretch stands out from the rest of the day.
                if isLive, let last = segments.last?.last {
                    let glowColor = snapshot.range(of: last).color
                    let lit = segments.last!.filter { $0.date >= last.date.addingTimeInterval(-3600) }
                    if lit.count > 1 {
                        // One soft layer: each extra series is redrawn on every scrub step.
                        ForEach(lit, id: \.date) { reading in
                            LineMark(x: .value("Time", reading.date),
                                     y: .value("Glucose", unit.convert(reading.mgdl)),
                                     series: .value("Series", "glow"))
                                .interpolationMethod(.catmullRom)
                                .lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
                                .foregroundStyle(LinearGradient(colors: [glowColor.opacity(0), glowColor.opacity(0.3)],
                                                                startPoint: .leading, endPoint: .trailing))
                        }
                    }
                }

                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    let gradient = rangeGradient(segment.map { unit.convert($0.mgdl) }, low: low, high: high)
                    ForEach(segment, id: \.date) { reading in
                        AreaMark(
                            x: .value("Time", reading.date),
                            yStart: .value("Floor", floor),
                            yEnd: .value("Glucose", unit.convert(reading.mgdl)),
                            series: .value("Series", "area \(index)")
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(rangeAreaGradient(top: segment.map { unit.convert($0.mgdl) }.max() ?? high,
                                                           bottom: floor, low: low, high: high))

                        LineMark(
                            x: .value("Time", reading.date),
                            y: .value("Glucose", unit.convert(reading.mgdl)),
                            series: .value("Series", "line \(index)")
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(gradient)
                        // A lone reading between two gaps still shows as a dot.
                        .symbol(.circle)
                        .symbolSize(segment.count == 1 ? 14 : 0)
                    }
                }

                ForEach(Array(gaps.enumerated()), id: \.offset) { index, gap in
                    ForEach([gap.from, gap.to], id: \.date) { r in
                        LineMark(
                            x: .value("Time", r.date),
                            y: .value("Glucose", unit.convert(r.mgdl)),
                            series: .value("Series", "gap \(index)")
                        )
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
                        .foregroundStyle(.white.opacity(0.45))
                    }
                    if gap.length >= ReadingGaps.labelFrom {
                        PointMark(
                            x: .value("Time", gap.middle),
                            y: .value("Glucose", unit.convert((gap.from.mgdl + gap.to.mgdl) / 2))
                        )
                        .symbolSize(0)
                        .annotation(position: .top, spacing: 2,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            HStack(spacing: 2) {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                Text(ReadingGaps.label(gap.length))
                            }
                            .scaledFont(size: 8, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(.black.opacity(0.6)))
                        }
                    }
                }

                // Colour strip along the bottom: low / in range / high over time,
                // readable even when the line is squeezed in the 12h view.
                ForEach(Array(zip(points, points.dropFirst())), id: \.0.date) { pair in
                    let (a, b) = pair
                    RectangleMark(
                        xStart: .value("From", a.date),
                        xEnd: .value("To", b.date.timeIntervalSince(a.date) > 20 * 60 ? a.date.addingTimeInterval(5 * 60) : b.date),
                        yStart: .value("Strip bottom", floor),
                        yEnd: .value("Strip top", floor + (ceiling - floor) * 0.035)
                    )
                    .foregroundStyle(snapshot.range(of: a).color)
                }

                // Projection: a band that widens with time, and a dashed line.
                ForEach(forecast, id: \.date) { p in
                    AreaMark(
                        x: .value("Time", p.date),
                        yStart: .value("Forecast low", max(unit.convert(p.low), floor)),
                        yEnd: .value("Forecast high", min(unit.convert(p.high), ceiling)),
                        series: .value("Series", "forecast band")
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(forecastColor(forecast, snapshot: snapshot).opacity(0.28))

                    LineMark(
                        x: .value("Time", p.date),
                        y: .value("Glucose", unit.convert(p.mgdl)),
                        series: .value("Series", "forecast")
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
                    .foregroundStyle(forecastColor(forecast, snapshot: snapshot).opacity(0.9))
                }

                // Logged meals, insulin, exercise and notes along the top edge.
                ForEach(events.filter { $0.date >= since && $0.date <= end }) { event in
                    RuleMark(x: .value("Time", event.date))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .foregroundStyle(event.kind.color.opacity(0.45))
                    PointMark(x: .value("Time", event.date), y: .value("Event", ceiling))
                        .symbol {
                            Image(systemName: event.kind.symbol)
                                .scaledFont(size: 8, weight: .bold)
                                .foregroundStyle(.black)
                                .frame(width: 15, height: 15)
                                .background(Circle().fill(event.kind.color))
                                // The falling copy stands in for it until it lands.
                                .opacity(drop?.event.id == event.id && drop?.landed == false ? 0 : 1)
                        }
                }

                // Insulin doses on the line, sized by units.
                ForEach(events.filter { $0.kind == .insulin && $0.date >= since && $0.date <= end }) { dose in
                    if let at = ChartLayers.reading(near: dose.date, in: points) {
                        PointMark(x: .value("Time", dose.date), y: .value("Glucose", unit.convert(at.mgdl)))
                            .symbolSize(ChartLayers.doseSize(dose.amount ?? 0))
                            .foregroundStyle(LoggedEvent.Kind.insulin.color.opacity(0.85))
                            .annotation(position: .bottom, spacing: 1) {
                                if let units = dose.amount {
                                    Text(String(format: units < 10 ? L("%.1fU") : L("%.0fU"), units))
                                        .scaledFont(size: 8, weight: .bold, design: .rounded)
                                        .foregroundStyle(LoggedEvent.Kind.insulin.color)
                                }
                            }
                    }
                }

                ForEach(episodes, id: \.start) { e in
                    PointMark(x: .value("Time", e.start.addingTimeInterval(e.length / 2)), y: .value("Marker", markerY))
                        .symbol {
                            HStack(spacing: 1) {
                                Image(systemName: e.kind == .low ? "arrow.down" : "arrow.up")
                                Text(ReadingGaps.label(e.length))
                            }
                            .scaledFont(size: 7, weight: .heavy)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(e.kind.color))
                            .foregroundStyle(.black)
                        }
                }

                ForEach(selected.map { [$0] } ?? [], id: \.date) { selected in
                    let color = snapshot.range(of: selected).color
                    RuleMark(x: .value("Time", selected.date))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(.white.opacity(0.5))
                    PointMark(
                        x: .value("Time", selected.date),
                        y: .value("Glucose", unit.convert(selected.mgdl))
                    )
                    .symbolSize(70)
                    .foregroundStyle(color)
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) {
                        VStack(spacing: 0) {
                            Text(unit.format(selected.mgdl))
                                .scaledFont(size: 13, weight: .heavy, design: .rounded)
                                .foregroundStyle(color)
                            Text(selected.date, format: .dateTime.hour().minute())
                                .scaledFont(size: 9, weight: .medium)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.75)))
                    }
                }

                PointMark(
                    x: .value("Time", snapshot.current.date),
                    y: .value("Glucose", unit.convert(snapshot.current.mgdl))
                )
                .symbolSize(isLive ? (selected == nil ? 70 : 40) : 0)
                .foregroundStyle(.white)
                .annotation(position: .top, spacing: 2) {
                    if selected == nil {
                        Text(unit.format(snapshot.current.mgdl))
                            .scaledFont(size: 11, weight: .bold, design: .rounded)
                            .foregroundStyle(tint)
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let drop, let start = drop.start, let plot = proxy.plotFrame,
                       let mark = proxy.position(for: (drop.event.date, ceiling)) {
                        let to = CGPoint(x: geo[plot].origin.x + mark.x, y: geo[plot].origin.y + mark.y)
                        EventDropView(event: drop.event, start: start, to: to)
                    }
                    if let flight, isLive, selected == nil, !reduceMotion,
                       Date.now.timeIntervalSince(flight) < Self.flightLength, let plot = proxy.plotFrame,
                       let dot = proxy.position(for: (snapshot.current.date, unit.convert(snapshot.current.mgdl))) {
                        let to = CGPoint(x: geo[plot].origin.x + dot.x, y: geo[plot].origin.y + dot.y - 10)
                        let from = CGPoint(x: geo.size.width / 2, y: -14)
                        TimelineView(.animation) { context in
                            // Waits for the page to settle, then eases out into the point.
                            let t = min(max((context.date.timeIntervalSince(flight) - 0.2) / (Self.flightLength - 0.2), 0), 1)
                            let p = 1 - pow(1 - t, 3)
                            Text(unit.format(snapshot.current.mgdl))
                                .scaledFont(size: 40, weight: .heavy, design: .rounded)
                                .foregroundStyle(tint)
                                .scaleEffect(1 - 0.72 * p)
                                .opacity(t >= 1 ? 0 : 1 - 0.6 * max(0, p - 0.6) / 0.4)
                                .position(x: from.x + (to.x - from.x) * p, y: from.y + (to.y - from.y) * p)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture().onEnded { tap in
                                guard let plot = proxy.plotFrame else { return }
                                let x = tap.location.x - geo[plot].origin.x
                                // An episode marker opens that episode.
                                let local = CGPoint(x: x, y: tap.location.y - geo[plot].origin.y)
                                if let hit = episodes.first(where: { e in
                                    guard let p = proxy.position(for: (e.start.addingTimeInterval(e.length / 2), markerY)) else { return false }
                                    return abs(p.x - local.x) < 22 && abs(p.y - local.y) < 14
                                }) {
                                    let origin = geo.frame(in: .global).origin
                                    openGrowing(hit, at: CGPoint(x: origin.x + tap.location.x, y: origin.y + tap.location.y))
                                    return
                                }
                                guard let date: Date = proxy.value(atX: x) else { return }
                                let nearest = points.min {
                                    abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                                }
                                if let nearest, nearest != selected {
                                    select(nearest)
                                } else {
                                    clearSelection()
                                }
                            }
                        )
                }
            }
            .chartBackground { proxy in ChartZonePatterns(proxy: proxy, low: low, high: high) }
            .chartYScale(domain: floor...ceiling)
            .chartXScale(domain: since...max(end.addingTimeInterval(120),
                                                 forecast.last?.date.addingTimeInterval(60) ?? .distantPast))
            .accessibilityElement(children: .ignore)
            .accessibilityChartDescriptor(GlucoseAudioGraph(title: L("Glucose, last \(hours) hours"), points: points, unit: unit,
                                                            low: snapshot.targetLow, high: snapshot.targetHigh))
            .accessibilityLabel("Glucose chart")
            .accessibilityValue(Spoken.chart(points, hours: hours, unit: unit,
                                             low: snapshot.targetLow, high: snapshot.targetHigh)
                                + yesterdaySpoken(yesterday, at: end))
            .focusable(selected != nil)
            .focused($crownFocused)
            .focusEffectDisabled()
            .digitalCrownRotation(
                $crown,
                from: 0,
                through: Double(max(timeline.count - 1, 0)),
                by: 1,
                sensitivity: .low,
                isContinuous: false,
                isHapticFeedbackEnabled: true
            )
            .onChange(of: crown) { _, value in
                let index = Int(value.rounded())
                guard selected != nil, timeline.indices.contains(index), timeline[index] != selected else { return }
                move(to: timeline[index])
            }
            .overlay(alignment: .topLeading) {
                if !isLive {
                    Button { clearSelection() } label: {
                        HStack(spacing: 3) {
                            Text(end, format: .dateTime.weekday(.abbreviated).day())
                            Image(systemName: "forward.end.fill").scaledFont(size: 8)
                        }
                        .scaledFont(size: 10, weight: .semibold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: hours <= 3 ? 1 : (hours <= 6 ? 2 : 3))) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel(format: .dateTime.hour())
                        .font(.system(size: 9))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel().font(.system(size: 9))
                }
            }
            .chartPlotStyle { $0.drawIn(reveal) }
            .animation(.smooth, value: hours)

            // The key sits under the chart, not on it, so nothing covers the curve.
            if !yesterday.isEmpty || !usualPoints.isEmpty || insulinCurve != nil || carbCurve != nil {
                HStack(spacing: 8) {
                    if !yesterday.isEmpty {
                        HStack(spacing: 3) {
                            Capsule().fill(.white.opacity(0.4)).frame(width: 9, height: 2)
                            Text("yesterday")
                        }
                    }
                    if !usualPoints.isEmpty {
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.25)).frame(width: 9, height: 6)
                            Text("usual")
                        }
                    }
                    if insulinCurve != nil {
                        Image(systemName: "syringe.fill").foregroundStyle(LoggedEvent.Kind.insulin.color)
                    }
                    if carbCurve != nil {
                        Image(systemName: "fork.knife").foregroundStyle(LoggedEvent.Kind.meal.color)
                    }
                }
                .scaledFont(size: 9, weight: .medium)
                .foregroundStyle(.white.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
                .padding(.top, -4)
                .opacity(selected == nil ? 1 : 0)
                .accessibilityHidden(true)
            }

            HStack(spacing: 4) {
                ForEach([3, 6, 12], id: \.self) { h in
                    Button {
                        hours = h
                        clearSelection()
                    } label: {
                        Text("\(h)h")
                            .scaledFont(size: 12, weight: .bold, design: .rounded)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .background(
                                Capsule().fill(hours == h ? tint.opacity(0.9) : .white.opacity(0.12))
                            )
                            .foregroundStyle(hours == h ? .black : .white)
                    }
                    .buttonStyle(.plain)
                }
                Button { logging = true } label: {
                    Image(systemName: "plus")
                        .scaledFont(size: 13, weight: .heavy)
                        .frame(width: 30, height: 24)
                        .background(Capsule().fill(.white.opacity(0.9)))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log meal, insulin or exercise")
            }
        }
        .sheet(isPresented: $logging) { LogEventView() }
        .modifier(DrawInTrigger(progress: $reveal))
        .onChange(of: events.map(\.id)) { old, new in
            let added = Set(new).subtracting(old)
            guard !reduceMotion, !added.isEmpty,
                  let event = events.filter({ added.contains($0.id) && abs($0.date.timeIntervalSinceNow) < 10 * 60 })
                    .max(by: { $0.date < $1.date }) else { return }
            drop = EventDrop(event: event)
            if !logging { startDrop() }
        }
        .onChange(of: logging) { _, open in if !open { startDrop() } }
        .task(id: Calendar.current.startOfDay(for: snapshot.current.date)) {
            let readings = timeline, today = snapshot.current.date
            usual = await Task.detached { TypicalBand.band(readings, today: today) }.value
        }
        .padding(.horizontal, 4)
        .overlay {
            // The episode grows out of its marker over the chart; X closes it back into it.
            if let panel {
                GeometryReader { geo in
                    let frame = geo.frame(in: .global)
                    let anchor = UnitPoint(x: (panel.point.x - frame.minX) / max(frame.width, 1),
                                           y: (panel.point.y - frame.minY) / max(frame.height, 1))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Button { closePanel() } label: {
                                Image(systemName: "xmark")
                                    .scaledFont(size: 12, weight: .heavy)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(.white.opacity(0.15)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Close")
                            Spacer(minLength: 0)
                        }
                        ScrollView {
                            EpisodeRow(episode: panel.episode, readings: timeline, unit: unit,
                                       low: snapshot.targetLow, high: snapshot.targetHigh)
                        }
                    }
                    .padding(6)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                    .background(
                        RoundedRectangle(cornerRadius: 18)
                            .fill(.black)
                            .overlay(RoundedRectangle(cornerRadius: 18)
                                .fill(panel.episode.kind.color.opacity(0.18)))
                    )
                    .scaleEffect(panel.open ? 1 : 0.06, anchor: anchor)
                    .opacity(panel.open ? 1 : 0)
                }
                .accessibilityAddTraits(.isModal)
            }
        }
        .pageBackground(tint)
        .pageTitle(L("History"), icon: "chart.xyaxis.line", color: tint)
    }
}

extension ChartPage {
    /// After the log sheet has slid away.
    private func startDrop() {
        guard let pending = drop, pending.start == nil else { return }
        let start = Date.now.addingTimeInterval(0.35)
        drop?.start = start
        Task {
            try? await Task.sleep(for: .seconds(0.35 + EventDropView.fall))
            if drop?.event.id == pending.event.id { drop?.landed = true }
            try? await Task.sleep(for: .seconds(EventDropView.ripple))
            if drop?.event.id == pending.event.id { drop = nil }
        }
    }

    fileprivate func yesterdaySpoken(_ yesterday: [GlucoseReading], at date: Date) -> String {
        guard let near = yesterday.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
              abs(near.date.timeIntervalSince(date)) < 20 * 60 else { return "" }
        return L(". This time yesterday: \(unit.format(near.mgdl))")
    }

    /// Coloured by where the projection ends up.
    fileprivate func forecastColor(_ forecast: [Forecast.Point], snapshot: GlucoseSnapshot) -> Color {
        guard let last = forecast.last else { return .white }
        return GlucoseRange(last.mgdl, low: snapshot.targetLow, high: snapshot.targetHigh).color
    }

    /// Opens the episode out of its marker.
    fileprivate func openGrowing(_ episode: Episodes.Episode, at point: CGPoint) {
        panel = (episode, point, reduceMotion)
        if !reduceMotion { withAnimation(.spring(duration: 0.35, bounce: 0.15)) { panel?.open = true } }
    }

    /// Shrinks the episode back into its marker.
    fileprivate func closePanel() {
        guard !reduceMotion else { panel = nil; return }
        withAnimation(.easeIn(duration: 0.22)) { panel?.open = false } completion: { panel = nil }
    }

    fileprivate func select(_ reading: GlucoseReading) {
        withAnimation(.snappy) { selected = reading }
        crown = Double(timeline.firstIndex(of: reading) ?? 0)
        crownFocused = true
    }

    /// Moves the selection; pans the window when the reading leaves it.
    fileprivate func move(to reading: GlucoseReading) {
        // A tap you can feel when the line crosses into or out of range.
        if let previous = selected {
            let from = snapshot.range(of: previous), to = snapshot.range(of: reading)
            if from != to {
                let haptic: WKHapticType = to == .inRange ? .success : to == .low ? .directionDown : .directionUp
                WKInterfaceDevice.current().play(haptic)
            }
        }
        let span = Double(hours) * 3600
        let end = windowEnd ?? snapshot.current.date
        // The marker just moves: animating the selection made Charts re-animate
        // every mark on each Crown step. Only shifting the window animates.
        selected = reading
        if reading.date < end.addingTimeInterval(-span) || reading.date > end {
            let newEnd = reading.date.addingTimeInterval(span * 0.25)
            withAnimation(.snappy) { windowEnd = newEnd >= snapshot.current.date ? nil : newEnd }
        }
    }

    fileprivate func clearSelection() {
        withAnimation(.snappy) {
            selected = nil
            windowEnd = nil
        }
        crownFocused = false
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .scaledFont(size: 9, weight: .bold)
                .foregroundStyle(.secondary)
            Text(value)
                .scaledFont(size: 18, weight: .bold, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(tint)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .cardSurface(cornerRadius: 10, opacity: 0.08)
    }
}

// MARK: - Status banner

/// The most important thing to know besides the number: connection or sensor trouble.
struct StatusNotice: Equatable {
    let icon: String
    let text: String
    let color: Color
    /// Used when the banner shares its row.
    var shortText: String? = nil
    /// Set when the banner is about LibreLinkUp; tapping it opens the details.
    var problem: ConnectionHealth.Problem? = nil
    /// About readings not arriving; tapping it opens what to check.
    var signal = false

    static func current(snapshot: GlucoseSnapshot, error: String?, offline: Bool,
                        minutesToLow: Int? = nil, minutesToHigh: Int? = nil,
                        problem: ConnectionHealth.Problem? = nil, now: Date) -> StatusNotice? {
        if let minutesToLow, !snapshot.isStale(at: now) {
            return StatusNotice(icon: "arrow.down.right.circle.fill", text: L("Low predicted in ~\(minutesToLow) min"), color: GlucoseRange.low.color,
                                shortText: L("Low in ~\(minutesToLow) min"))
        }
        if let problem, problem != .network {
            return StatusNotice(icon: problem.needsUser ? "person.crop.circle.badge.exclamationmark" : "exclamationmark.icloud.fill",
                                text: problem.needsUser ? problem.shortText : problem.title,
                                color: problem.needsUser ? .red : .orange,
                                shortText: problem.shortText, problem: problem)
        }
        if offline {
            return StatusNotice(icon: "wifi.slash", text: L("Offline · last reading shown"), color: .orange, shortText: L("Offline"))
        }
        if let error {
            return StatusNotice(icon: "exclamationmark.triangle.fill", text: error, color: .orange)
        }
        // Below the connection notices: a predicted high matters less than knowing data is missing.
        if let minutesToHigh, !snapshot.isStale(at: now) {
            return StatusNotice(icon: "arrow.up.right.circle.fill", text: L("High predicted in ~\(minutesToHigh) min"),
                                color: GlucoseRange.high.color, shortText: L("High in ~\(minutesToHigh) min"))
        }
        if let sensor = snapshot.sensor {
            switch sensor.status(at: now) {
            case .warmingUp(let remaining):
                return StatusNotice(icon: "hourglass", text: L("Sensor warming up · \(SensorInfo.format(remaining))"), color: .yellow,
                                    shortText: L("Warming up · \(SensorInfo.format(remaining))"))
            case .expired where snapshot.current.date <= sensor.expires:
                return StatusNotice(icon: "sensor.tag.radiowaves.forward.fill", text: L("Sensor ended · replace it"), color: .red, shortText: L("Sensor ended"))
            case .expired:
                // Still sending readings past the assumed end (lifetime setting too short).
                break
            case .active(let remaining) where remaining < 24 * 3600:
                return StatusNotice(icon: "sensor.tag.radiowaves.forward.fill", text: L("Sensor ends in \(SensorInfo.format(remaining))"), color: .yellow,
                                    shortText: L("Ends in \(SensorInfo.format(remaining))"))
            case .active:
                break
            }
        }
        let icon = "antenna.radiowaves.left.and.right.slash"
        switch SignalCheck.state(snapshot, now: now) {
        case .ok, .late(_, phoneSide: false):
            // Late but the server wasn't reached recently: the next fetch will tell.
            break
        case .late(let minutes, phoneSide: true):
            return StatusNotice(icon: icon, text: L("Sensor reading late · \(minutes) min"), color: .yellow,
                                shortText: L("Late · \(minutes) min"), signal: true)
        case .lost(_, phoneSide: true):
            return StatusNotice(icon: icon, text: L("No sensor signal · phone isn't sending"), color: .orange,
                                shortText: L("No sensor signal"), signal: true)
        case .lost(_, phoneSide: false):
            return StatusNotice(icon: icon, text: L("No new readings from the sensor"), color: .orange,
                                shortText: L("No new readings"), signal: true)
        }
        return nil
    }
}

/// Close watch countdown on the main page, while nothing more urgent is showing.
/// The hero's pills (status, close watch, on board): one size, padding and
/// shape, tinted by what they're about.
struct HeroPill: ViewModifier {
    let color: Color
    var fill: Double = 0.15

    func body(content: Content) -> some View {
        content
            .scaledFont(size: 10, weight: .semibold, design: .rounded)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minHeight: 20)
            .background(Capsule().fill(color.opacity(fill)))
    }
}

extension View {
    func heroPill(_ color: Color, fill: Double = 0.15) -> some View { modifier(HeroPill(color: color, fill: fill)) }
}

struct CloseWatchPill: View {
    let endsAt: Date

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "eye.fill")
            // Shorter label before it would truncate ("Close…").
            ViewThatFits(in: .horizontal) {
                Text("Close watch")
                Text("Watch")
            }
            Text(timerInterval: Date.now...max(endsAt, .now), countsDown: true)
                .monospacedDigit()
                .frame(maxWidth: 44)
        }
        .foregroundStyle(.cyan)
        .heroPill(.cyan)
    }
}

/// Logged insulin and carbs still active (estimate).
struct OnBoardPill: View {
    let insulin: Double
    let carbs: Double
    /// Next to a banner: insulin only (or carbs if there's no insulin), no caption.
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            if insulin >= 0.05 {
                HStack(spacing: 2) {
                    Image(systemName: "syringe.fill")
                    Text(LF("%.1f U", insulin)).monospacedDigit()
                }
                .foregroundStyle(LoggedEvent.Kind.insulin.color)
            }
            if carbs >= 1, !(compact && insulin >= 0.05) {
                HStack(spacing: 2) {
                    Image(systemName: "fork.knife")
                    Text("\(Int(carbs.rounded())) g").monospacedDigit()
                }
                .foregroundStyle(LoggedEvent.Kind.meal.color)
            }
            if !compact { Text("on board").foregroundStyle(.secondary) }
        }
        .fixedSize()
        .heroPill(.white, fill: 0.1)
        .accessibilityElement(children: .combine)
    }
}

struct StatusBanner: View {
    let notice: StatusNotice
    var compact = false

    var body: some View {
        Label {
            if compact {
                Text(notice.shortText ?? notice.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else if let short = notice.shortText {
                // One line reads better in a capsule than two: the full text if it
                // fits (big watches, normal text size), else the short form.
                ViewThatFits(in: .horizontal) {
                    Text(notice.text).lineLimit(1).fixedSize()
                    Text(short).lineLimit(1).minimumScaleFactor(0.7)
                }
            } else {
                Text(notice.text).lineLimit(2)
            }
        } icon: {
            Image(systemName: notice.icon)
        }
        .foregroundStyle(notice.color)
        .heroPill(notice.color)
    }
}

// MARK: - Page titles

/// A bold, coloured title in the top-left corner, replacing the system's small grey one.
/// On pushed screens it doubles as the back button, since it takes that slot.
struct PageTitle: ViewModifier {
    let title: String
    let icon: String
    let color: Color
    var back = false
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(back)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if back {
                        Button { dismiss() } label: { label(leading: "chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back")
                    } else {
                        label(leading: icon).accessibilityAddTraits(.isHeader)
                    }
                }
            }
    }

    private func label(leading: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: leading)
                .scaledFont(size: 13, weight: .bold)
            Text(title)
                .scaledFont(size: 18, weight: .bold, design: .rounded)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(color)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }
}

extension View {
    func pageTitle(_ title: String, icon: String, color: Color, back: Bool = false) -> some View {
        modifier(PageTitle(title: title, icon: icon, color: color, back: back))
    }
}

// MARK: - Connection problems

/// What went wrong with LibreLinkUp and what to do; signing in again keeps
/// history and logs.
struct ConnectionProblemView: View {
    let problem: ConnectionHealth.Problem
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmSignOut = false
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(problem.title).font(.headline)
                Text(problem.message).font(.footnote).foregroundStyle(.secondary)
                if let state = ConnectionHealth.state {
                    Text("Since \(state.since.formatted(date: .omitted, time: .shortened)) · \(state.failures) tries")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                if problem == .signIn, let email = store.accountEmail {
                    Text(email).font(.footnote).lineLimit(1).minimumScaleFactor(0.7)
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                    Button {
                        Task {
                            if await store.signIn(email: email, password: password) { dismiss() } else { failed = true }
                        }
                    } label: {
                        if store.isLoading { ProgressView() } else { Text("Sign In Again") }
                    }
                    .disabled(password.isEmpty || store.isLoading)
                    if failed, let error = store.errorMessage, !store.isLoading {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Use Another Account", role: .destructive) { confirmSignOut = true }
                        .font(.footnote)
                } else {
                    Button {
                        Task {
                            await store.refresh(force: true)
                            if store.connectionProblem == nil { dismiss() }
                        }
                    } label: {
                        if store.isLoading { ProgressView() } else { Text("Try Now") }
                    }
                    .disabled(store.isLoading)
                }
            }
        }
        .navigationTitle("LibreLinkUp")
        .confirmationDialog("Sign out? History and logs on the watch are deleted.", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { store.signOut() }
        }
    }
}

/// Readings aren't arriving: where the problem likely is and what to check.
struct SignalHelpView: View {
    @EnvironmentObject private var store: GlucoseStore

    /// Where readings stop on their way from the sensor to the watch.
    enum Break: Equatable {
        case none
        /// The server is current but has nothing new: sensor → phone → upload.
        case upstream
        /// The watch hasn't reached the server lately.
        case watch
        case unknown
    }

    static func breakPoint(_ snapshot: GlucoseSnapshot, state: SignalCheck.State, now: Date) -> Break {
        if state == .ok { return .none }
        if state.phoneSide { return .upstream }
        return now.timeIntervalSince(snapshot.fetchedAt) > SignalCheck.serverFresh ? .watch : .unknown
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                if let snapshot = store.snapshot {
                    let state = SignalCheck.state(snapshot, now: context.date)
                    let point = Self.breakPoint(snapshot, state: state, now: context.date)
                    VStack(alignment: .leading, spacing: 8) {
                        hero(snapshot, state: state, now: context.date)
                        chain(point, color: color(state))
                        if point != .none { checklist(point) }
                        Button {
                            Task { await store.refresh(force: true) }
                        } label: {
                            HStack(spacing: 5) {
                                if store.isLoading {
                                    ProgressView().frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(store.isLoading ? "Checking…" : "Check now")
                            }
                            .scaledFont(size: 13, weight: .semibold)
                            .frame(maxWidth: .infinity)
                        }
                        .tint(color(state))
                        .disabled(store.isLoading)
                        Text("Last checked \(time(snapshot.fetchedAt))")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .pageTitle(L("Sensor"), icon: "sensor.fill", color: .orange, back: true)
    }

    // MARK: Cards

    /// How long it has been, the last value (faded), and one line on why.
    private func hero(_ snapshot: GlucoseSnapshot, state: SignalCheck.State, now: Date) -> some View {
        let tint = color(state)
        let minutes = max(Int(now.timeIntervalSince(snapshot.current.date) / 60), 0)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: state == .ok ? "dot.radiowaves.left.and.right"
                                               : "antenna.radiowaves.left.and.right.slash")
                    .foregroundStyle(tint)
                    .symbolEffect(.pulse, options: .repeating, isActive: state != .ok)
                Text(headline(state))
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(age(minutes))
                        .scaledFont(size: 30, weight: .heavy, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(tint.gradient)
                        .contentTransition(.numericText())
                    Text(state == .ok ? "since the last reading" : "without a new reading")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(store.unit.format(snapshot.current.mgdl))
                        .scaledFont(size: 18, weight: .bold, design: .rounded)
                        .foregroundStyle(state == .ok ? .primary : .secondary)
                    Text("at \(time(snapshot.current.date))")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            Text(detail(snapshot, state: state))
                .scaledFont(size: 11)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(state == .ok ? 0 : 0.1), in: RoundedRectangle(cornerRadius: 12))
        .cardSurface()
        .accessibilityElement(children: .combine)
    }

    /// Sensor → phone → cloud → watch, with the broken link marked.
    private func chain(_ point: Break, color: Color) -> some View {
        let stops: [(String, String)] = [("sensor.fill", L("Sensor")), ("iphone", L("Phone")),
                                         ("cloud.fill", L("Server")), ("applewatch", String(localized: "Watch (device)", defaultValue: "Watch", bundle: Localized.bundle))]
        // Links: 0 sensor→phone, 1 phone→server, 2 server→watch.
        func broken(_ link: Int) -> Bool {
            switch point {
            case .none: false
            case .upstream: link < 2
            case .watch: link == 2
            case .unknown: true
            }
        }
        // With the server out of reach, the links before it can't be checked.
        func known(_ link: Int) -> Bool { point != .watch || link == 2 }
        func reached(_ stop: Int) -> Bool {
            switch point {
            case .none: true
            case .upstream: stop >= 2
            case .watch: stop < 3
            case .unknown: false
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                ForEach(0..<stops.count, id: \.self) { i in
                    VStack(spacing: 3) {
                        Image(systemName: stops[i].0)
                            .scaledFont(size: 13, weight: .semibold)
                            .foregroundStyle(reached(i) ? Color.white : color)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(reached(i) ? Color.white.opacity(0.12) : color.opacity(0.22)))
                        Text(stops[i].1)
                            .scaledFont(size: 8, weight: .medium)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if i < stops.count - 1 {
                        link(broken: broken(i), known: known(i), color: color)
                            .padding(.bottom, 13)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            Text(where_(point))
                .scaledFont(size: 11, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func link(broken: Bool, known: Bool, color: Color) -> some View {
        ZStack {
            if broken {
                Line()
                    .stroke(color.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
                    .frame(height: 2)
                Image(systemName: "xmark")
                    .scaledFont(size: 7, weight: .black)
                    .foregroundStyle(.black)
                    .frame(width: 12, height: 12)
                    .background(Circle().fill(color))
            } else {
                Capsule().fill(known ? GlucoseRange.inRange.color.opacity(0.7) : .white.opacity(0.2))
                    .frame(height: 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 2)
    }

    /// What to check, only for the side that's broken.
    private func checklist(_ point: Break) -> some View {
        let phone: [(String, String)] = [
            ("iphone.radiowaves.left.and.right", L("Phone within a few metres of the sensor")),
            ("dot.radiowaves.left.and.right", L("Bluetooth on")),
            ("app.badge", L("Libre app open in the background, not force-quit")),
            ("wifi", L("Phone online")),
            ("exclamationmark.triangle", L("No sensor error or end in the Libre app")),
        ]
        let watch: [(String, String)] = [
            ("wifi", L("Watch on Wi-Fi, or near its phone")),
            ("airplane", L("Airplane mode off")),
            ("arrow.triangle.2.circlepath", L("Tap Check now to try again")),
        ]
        let items = point == .upstream ? phone : point == .watch ? watch : watch + phone
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "checklist").foregroundStyle(.yellow)
                Text("Check")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                if i > 0 { Divider().opacity(0.4) }
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: item.0)
                        .scaledFont(size: 11)
                        .foregroundStyle(.yellow)
                        .frame(width: 16)
                    Text(item.1)
                        .scaledFont(size: 12)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .cardSurface()
    }

    // MARK: Text

    private func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    private func age(_ minutes: Int) -> String {
        minutes < 60 ? L("\(minutes) min") : L("\(minutes / 60)h \(minutes % 60)m")
    }

    private func color(_ state: SignalCheck.State) -> Color {
        switch state {
        case .ok: GlucoseRange.inRange.color
        case .late: .yellow
        case .lost: .orange
        }
    }

    private func headline(_ state: SignalCheck.State) -> String {
        switch state {
        case .ok: L("Readings are arriving")
        case .late(_, true): L("Sensor reading late")
        case .lost(_, true): L("No sensor signal")
        case .late(_, false), .lost(_, false): L("No new readings")
        }
    }

    private func detail(_ snapshot: GlucoseSnapshot, state: SignalCheck.State) -> String {
        if state == .ok { return L("New readings normally arrive about once a minute.") }
        if state.phoneSide {
            return L("LibreLinkUp answered at \(time(snapshot.fetchedAt)) but has nothing newer. The phone isn't sending readings.")
        }
        return L("The watch last reached LibreLinkUp at \(time(snapshot.fetchedAt)).")
    }

    private func where_(_ point: Break) -> String {
        switch point {
        case .none: L("Everything is connected.")
        case .upstream: L("Readings stop before the server: between the sensor and the phone.")
        case .watch: L("The server is likely fine: the watch can't reach it.")
        case .unknown: L("Not sure where readings stop yet.")
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

struct EventDrop: Equatable {
    let event: LoggedEvent
    var start: Date?
    var landed = false
}

/// A logged entry's icon falling onto its spot along the chart's top edge, with a ripple.
struct EventDropView: View {
    let event: LoggedEvent
    let start: Date
    let to: CGPoint

    static let fall: TimeInterval = 0.55
    static let ripple: TimeInterval = 0.5

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            let f = min(max(t / Self.fall, 0), 1)
            // Falls with gravity, then a small bounce.
            let y = f < 1 ? -24 + (to.y + 24) * f * f : to.y - bounce(t - Self.fall)
            let r = min(max((t - Self.fall) / Self.ripple, 0), 1)
            ZStack {
                if r > 0 && r < 1 {
                    Circle()
                        .stroke(event.kind.color, lineWidth: 2)
                        .frame(width: 15 + 26 * r, height: 15 + 26 * r)
                        .opacity(1 - r)
                        .position(to)
                }
                if t >= 0 && t < Self.fall + Self.ripple {
                    Image(systemName: event.kind.symbol)
                        .scaledFont(size: 8, weight: .bold)
                        .foregroundStyle(.black)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(event.kind.color))
                        .scaleEffect(1.3 - 0.3 * f)
                        .position(x: to.x, y: y)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func bounce(_ t: TimeInterval) -> Double {
        guard t > 0, t < 0.25 else { return 0 }
        return sin(t / 0.25 * .pi) * 5
    }
}

/// Holds a dial's contents without letting them change its size. The number
/// inside is sized from the measured dial, so if the number could also push the
/// dial bigger or smaller, the two would keep re-measuring each other; on a
/// watch that hung the first screen until watchOS killed the app.
/// Makes the dial a button, and on watchOS 11 the page's double-tap action.
/// The press only nudges the dial, so the reading never looks greyed out.
struct HeroTap: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            let button = Button(action: action) { content.contentShape(Rectangle()) }
                .buttonStyle(HeroPressStyle())
            if #available(watchOS 11, *) {
                button.handGestureShortcut(.primaryAction)
            } else {
                button
            }
        } else {
            content
        }
    }
}

private struct HeroPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

struct DialBox<Content: View>: View {
    /// Fill the space offered and size from that alone; otherwise hug the contents
    /// (the plain number styles, whose number isn't sized from the dial).
    let fixed: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if fixed {
            Color.clear.overlay { content }
        } else {
            content
        }
    }
}

/// The line under the dial: trend, change and reading age, or "Signal lost".
struct HeroStatusRow: View {
    let snapshot: GlucoseSnapshot
    let stale: Bool
    let glance: Bool
    let ink: Color
    let deltaText: String
    let unitLabel: String
    let rate: Double?
    var showUnit = false
    var showArrow = true
    var size: CGFloat = 12

    var body: some View {
        let quiet = glance ? AnyShapeStyle(.black.opacity(0.6)) : AnyShapeStyle(.secondary)
        HStack(spacing: 5) {
            Circle()
                .fill(stale ? Color.orange : ink)
                .frame(width: 6, height: 6)
                .phaseAnimator([0.35, 1.0]) { dot, phase in
                    dot.opacity(stale ? 1 : phase)
                } animation: { _ in .easeInOut(duration: 1.1) }
            if stale {
                // Which way it was heading when the signal went, greyed: it's old news.
                if showArrow && snapshot.current.trend != .unknown {
                    Image(systemName: "arrow.right")
                        .scaledFont(size: 10, weight: .black)
                        .rotationEffect(snapshot.current.trend.angle)
                        .foregroundStyle(.gray)
                }
                // The dial already says how long; here, when the last one was.
                Text("Last at \(snapshot.current.date.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(quiet)
            } else {
                if showArrow {
                    TrendArrow(trend: snapshot.current.trend, rate: rate)
                        .scaledFont(size: 10, weight: .black)
                        .foregroundStyle(ink)
                }
                Text(deltaText)
                    .monospacedDigit()
                    .foregroundStyle(ink)
                Text("·").foregroundStyle(quiet)
                if showUnit {
                    Text(unitLabel).foregroundStyle(quiet)
                    Text("·").foregroundStyle(quiet)
                }
            }
            if !stale {
                let late = SignalCheck.state(snapshot, now: .now) != .ok
                // Short form so it fits past a minute; ticks each second (the system slows it wrist-down).
                TimelineView(.periodic(from: snapshot.current.date, by: 1)) { tick in
                    Text(ReadingAge.short(tick.date.timeIntervalSince(snapshot.current.date)))
                }
                .foregroundStyle(late ? AnyShapeStyle(.orange) : quiet)
            }
        }
        .scaledFont(size: size, weight: .medium, design: .rounded)
        .lineLimit(1)
    }
}

/// Heart rate next to a low reading: "♥ 96", with its age once it's a few minutes old.
struct HeartPill: View {
    let sample: LowHeartRate.Sample
    let now: Date

    var body: some View {
        let age = Int(now.timeIntervalSince(sample.date) / 60)
        HStack(spacing: 2) {
            Image(systemName: "heart.fill")
                .scaledFont(size: 9, weight: .bold)
                .foregroundStyle(.pink)
                .symbolEffect(.pulse, options: .repeating)
            Text("\(Int(sample.bpm.rounded()))")
                .scaledFont(size: 11, weight: .bold, design: .rounded)
                .monospacedDigit()
            if age >= 3 {
                Text("\(age)m")
                    .scaledFont(size: 8)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Heart rate \(Int(sample.bpm.rounded())) beats a minute") + (age >= 3 ? L(", \(age) minutes ago") : ""))
    }
}
