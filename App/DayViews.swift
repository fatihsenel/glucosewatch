import SwiftUI
import Charts
import WatchKit

// MARK: - Week mosaic

/// The last seven days as small tiles: each day's curve, tinted by its time in
/// range. Tap one to replay that day.
struct WeekMosaicCard: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        if let snapshot = store.snapshot {
            let low = snapshot.targetLow, high = snapshot.targetHigh
            let days = WeekMosaic.days(store.timeline, now: .now, low: low, high: high)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: "square.grid.3x3.fill").foregroundStyle(.mint)
                    Text("Last 7 days").scaledFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    // The hint gives way to the title on small screens.
                    ViewThatFits(in: .horizontal) {
                        Text("Tap to replay").scaledFont(size: 9).foregroundStyle(.secondary).lineLimit(1)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(days, id: \.start) { day in
                        NavigationLink(destination: DayReplayView(day: day.start)) {
                            MosaicTile(day: day, low: low, high: high)
                        }
                        .buttonStyle(.plain)
                        .disabled(day.slots.count < 2)
                    }
                }
            }
            .padding(8)
            .cardSurface()
        }
    }
}

private struct MosaicTile: View {
    let day: WeekMosaic.Day
    let low: Double
    let high: Double

    var body: some View {
        let tint = tileColor
        VStack(spacing: 1) {
            MiniCurve(slots: day.slots, start: day.start, low: low, high: high)
                .stroke(tint, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .background(alignment: .center) {
                    // Target band behind the curve.
                    GeometryReader { geo in
                        let y = MiniCurve.y(high, low: low, high: high, in: geo.size.height)
                        let y2 = MiniCurve.y(low, low: low, high: high, in: geo.size.height)
                        Rectangle()
                            .fill(GlucoseRange.inRange.color.opacity(0.12))
                            .frame(height: max(y2 - y, 1))
                            .offset(y: y)
                    }
                }
                .frame(height: 22)
            // Small screens get the one-letter weekday instead of a cut-off "Tod…".
            ViewThatFits(in: .horizontal) {
                label(Calendar.current.isDateInToday(day.start) ? L("Today") : day.start.formatted(.dateTime.weekday(.abbreviated)))
                label(day.start.formatted(.dateTime.weekday(.narrow)))
            }
            .scaledFont(size: 8, weight: .semibold, design: .rounded)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(day.inRange == nil ? 0.04 : 0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.start.formatted(.dateTime.weekday(.wide)))
        .accessibilityValue(day.inRange.map { "\(Int(($0 * 100).rounded())) percent in range" } ?? "Not enough data")
        .accessibilityHint(day.slots.count < 2 ? "" : "Replays the day")
    }

    private func label(_ name: String) -> some View {
        HStack(spacing: 2) {
            Text(name).foregroundStyle(.secondary)
            if let share = day.inRange {
                Text("\(Int((share * 100).rounded()))%").foregroundStyle(tileColor)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var tileColor: Color { WeekMosaic.grade(day.inRange).color }
}

// MARK: - Day replay

/// Plays a day back on the dial: the Crown scrubs, Play runs the whole day in
/// about 12 seconds. The small chart below shows where in the day you are.
struct DayReplayView: View {
    let day: Date
    /// Older days are past the two-week timeline; their 15-minute archive plays instead.
    var archive: [GlucoseReading] = []
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var crown = 0.0
    @State private var playing = false
    @State private var player: Task<Void, Never>?
    @State private var started = false

    var body: some View {
        let recent = DayReplay.frames(store.timeline, day: day)
        let frames = recent.count >= 2 ? recent : DayReplay.frames(archive, day: day)
        Group {
            if let base = store.snapshot, frames.count >= 2 {
                content(frames, base: base)
            } else {
                Text("No readings that day.")
                    .scaledFont(size: 12)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(Calendar.current.isDateInToday(day) ? L("Today") : day.formatted(.dateTime.weekday(.abbreviated).day()))
        .onDisappear { stop() }
    }

    @ViewBuilder
    private func content(_ frames: [GlucoseReading], base: GlucoseSnapshot) -> some View {
        let index = min(max(Int(crown.rounded()), 0), frames.count - 1)
        let frame = frames[index]
        let unit = store.unit
        let range = GlucoseRange(frame.mgdl, low: base.targetLow, high: base.targetHigh)
        let tail = DayReplay.tail(frames, at: index, window: GlucoseDial.tailWindow)
        let snapshot: GlucoseSnapshot = {
            var s = base
            s.current = frame
            s.history = tail + [frame]
            return s
        }()

        VStack(spacing: 4) {
            ZStack {
                GlucoseDial(snapshot: snapshot, tint: range.color, style: .ring, recent: tail, unit: unit)
                VStack(spacing: -1) {
                    Text(unit.format(frame.mgdl))
                        .scaledFont(size: 30, weight: .heavy, design: .rounded)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: frame.mgdl))
                        .foregroundStyle(range.color.gradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text(frame.date, format: .dateTime.hour().minute())
                        .scaledFont(size: 11, weight: .semibold, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: frame.mgdl)
            }
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(frame.date.formatted(date: .omitted, time: .shortened)), \(unit.format(frame.mgdl)) \(unit.label)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: crown = Double(min(index + 1, frames.count - 1))
                case .decrement: crown = Double(max(index - 1, 0))
                @unknown default: break
                }
            }

            HStack(spacing: 6) {
                Button { playing ? stop() : play(frames) } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .scaledFont(size: 12, weight: .heavy)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white.opacity(0.9)))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Pause" : "Play the day")

                Chart {
                    RectangleMark(yStart: .value("Low", base.targetLow), yEnd: .value("High", base.targetHigh))
                        .foregroundStyle(GlucoseRange.inRange.color.opacity(0.12))
                    ForEach(Array(ReadingGaps.segments(frames).enumerated()), id: \.offset) { i, segment in
                        ForEach(segment, id: \.date) { r in
                            LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl),
                                     series: .value("Series", "s\(i)"))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1.2))
                        }
                    }
                    RuleMark(x: .value("Now", frame.date))
                        .foregroundStyle(range.color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartXScale(domain: Calendar.current.startOfDay(for: day)...Calendar.current.startOfDay(for: day).addingTimeInterval(86_400))
                .chartYScale(domain: 40...max(300, frames.map(\.mgdl).max() ?? 300))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 30)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 4)
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: Double(frames.count - 1), by: 1,
                              sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onChange(of: index) { old, new in
            // While scrubbing, a tap you can feel on crossing into or out of range.
            guard !playing, frames.indices.contains(old) else { return }
            let from = GlucoseRange(frames[old].mgdl, low: base.targetLow, high: base.targetHigh)
            if from != range {
                WKInterfaceDevice.current().play(range == .inRange ? .success : range == .low ? .directionDown : .directionUp)
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            if reduceMotion { crown = Double(frames.count - 1) } else { play(frames) }
        }
    }

    private func play(_ frames: [GlucoseReading]) {
        stop()
        if Int(crown.rounded()) >= frames.count - 1 { crown = 0 }
        playing = true
        let step = DayReplay.step(frameCount: frames.count)
        player = Task { @MainActor in
            while !Task.isCancelled, Int(crown.rounded()) < frames.count - 1 {
                try? await Task.sleep(for: .seconds(step))
                if Task.isCancelled { break }
                crown += 1
            }
            playing = false
        }
    }

    private func stop() {
        player?.cancel()
        player = nil
        playing = false
    }
}

// MARK: - Morning card

/// Last night, shown over the app on the first open after the night ends.
/// Fades away after a few seconds, or on a tap.
struct MorningOverlay: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var progress = 0.0

    static let duration: TimeInterval = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "sun.horizon.fill")
                    .foregroundStyle(.orange)
                    .symbolEffect(.bounce, value: progress > 0)
                Text("Good morning")
                    .scaledFont(size: 15, weight: .heavy, design: .rounded)
            }
            NightCard()
            // Time left before it fades; VoiceOver users dismiss it themselves.
            if !voiceOver {
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.6)).frame(width: geo.size.width * (1 - progress))
                        }
                }
                .frame(height: 3)
            }
            Text(voiceOver ? "Double-tap to continue" : "Tap to continue")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .padding(.leading, 6)
        // Clear of the page dots on the right edge.
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Continue", onDone)
        .task {
            guard !voiceOver else { return }
            withAnimation(.linear(duration: Self.duration)) { progress = 1 }
            try? await Task.sleep(for: .seconds(Self.duration))
            if !Task.isCancelled { onDone() }
        }
    }
}

// MARK: - Today's episodes

extension Episodes.Kind {
    var color: Color { self == .low ? GlucoseRange.low.color : GlucoseRange.high.color }
    var name: String { self == .low ? L("Low") : L("High") }
    var symbol: String { self == .low ? "arrow.down.circle.fill" : "arrow.up.circle.fill" }
}

/// Today's lows and highs in one line; opens the list.
struct EpisodesCard: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        if let snapshot = store.snapshot {
            let episodes = todaysEpisodes(store.timeline, snapshot: snapshot)
            let logged = DayStory.items(events: store.events, episodes: [], day: .now, now: .now).count
            let lows = episodes.filter { $0.kind == .low }.count
            let highs = episodes.count - lows
            let out = episodes.reduce(0) { $0 + $1.length }
            let card = HStack(spacing: 6) {
                Image(systemName: episodes.isEmpty ? "checkmark.circle.fill" : "waveform.path.ecg")
                    .foregroundStyle(episodes.isEmpty ? GlucoseRange.inRange.color : .white)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                    if episodes.isEmpty {
                        Text(logged > 0 ? "No lows or highs · \(logged) logged" : "No lows or highs")
                            .scaledFont(size: 10).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 6) {
                            if lows > 0 { Label("\(lows)", systemImage: "arrow.down").foregroundStyle(Episodes.Kind.low.color) }
                            if highs > 0 { Label("\(highs)", systemImage: "arrow.up").foregroundStyle(Episodes.Kind.high.color) }
                            Text(ReadingGaps.label(out) + L(" out")).foregroundStyle(.secondary)
                        }
                        .scaledFont(size: 10, weight: .semibold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 0)
                if !episodes.isEmpty || logged > 0 {
                    Image(systemName: "chevron.right").scaledFont(size: 10, weight: .bold).foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .cardSurface()
            .accessibilityElement(children: .combine)

            if episodes.isEmpty && logged == 0 {
                card
            } else {
                NavigationLink(destination: TodayStoryView()) { card }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens today's story: lows, highs and what you logged")
            }
        }
    }
}

func todaysEpisodes(_ timeline: [GlucoseReading], snapshot: GlucoseSnapshot, now: Date = .now) -> [Episodes.Episode] {
    let start = Calendar.current.startOfDay(for: now)
    return Episodes.find(timeline.filter { $0.date >= start }, low: snapshot.targetLow, high: snapshot.targetHigh, now: now)
}

struct EpisodeRow: View {
    let episode: Episodes.Episode
    let readings: [GlucoseReading]
    let unit: GlucoseUnit
    let low: Double
    let high: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set while the episode plays back: the line draws itself from here.
    @State private var replayStart: Date?
    static let replayLength: TimeInterval = 2.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: replayStart == nil)) { context in
            content(now: context.date)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: replay)
        .accessibilityAction(named: "Replay") { replay() }
    }

    private func replay() {
        guard !reduceMotion else { return }
        let start = Date.now
        replayStart = start
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.replayLength + 0.8))
            if replayStart == start { replayStart = nil }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let e = episode
        let pad: TimeInterval = 20 * 60
        let from = e.start.addingTimeInterval(-pad), to = e.end.addingTimeInterval(e.ongoing ? 0 : pad)
        let all = readings.filter { $0.date >= from && $0.date <= to }
        let limit = e.kind == .low ? low : high
        let values = all.map(\.mgdl) + [limit]
        let domain = ((values.min() ?? limit) - 8)...((values.max() ?? limit) + 8)
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        // How far the replay has drawn: eased, so it slows into the end.
        let progress: Double = replayStart.map { start in
            let t = min(max(now.timeIntervalSince(start) / Self.replayLength, 0), 1)
            return 1 - pow(1 - t, 2.2)
        } ?? 1
        let playing = replayStart != nil && progress < 1
        let cutoff = from.addingTimeInterval(progress * to.timeIntervalSince(from))
        let points = all.filter { $0.date <= cutoff }
        let reached = cutoff >= e.extreme.date
        // The header counts along with the line, then lands on the extreme.
        let shown = playing ? (reached ? e.extreme.mgdl : points.last?.mgdl ?? e.extreme.mgdl) : e.extreme.mgdl
        // A flash on the extreme as the line reaches it.
        let sinceReach = replayStart.map { now.timeIntervalSince($0) - Self.replayLength *
            (1 - pow(1 - e.extreme.date.timeIntervalSince(from) / max(to.timeIntervalSince(from), 1), 1 / 2.2)) }

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: e.kind.symbol).foregroundStyle(e.kind.color)
                Text(e.kind.name).scaledFont(size: 13, weight: .bold, design: .rounded)
                if e.ongoing {
                    Text("NOW")
                        .scaledFont(size: 8, weight: .heavy)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(Capsule().fill(e.kind.color.opacity(0.3)))
                        .foregroundStyle(e.kind.color)
                }
                Spacer(minLength: 0)
                Text(unit.format(shown))
                    .scaledFont(size: 15, weight: .heavy, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(playing && !reached ? .white : e.kind.color)
            }
            Chart {
                ForEach(Array(ReadingGaps.segments(points).enumerated()), id: \.offset) { i, segment in
                    ForEach(segment, id: \.date) { r in
                        AreaMark(x: .value("Time", r.date),
                                 yStart: .value("Limit", limit),
                                 yEnd: .value("Glucose", e.kind == .low ? min(r.mgdl, limit) : max(r.mgdl, limit)),
                                 series: .value("Series", "area \(i)"))
                            .foregroundStyle(e.kind.color.opacity(0.3))
                        LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl),
                                 series: .value("Series", "line \(i)"))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                }
                RuleMark(y: .value("Limit", limit))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .foregroundStyle(e.kind.color.opacity(0.7))
                if reached {
                    PointMark(x: .value("Time", e.extreme.date), y: .value("Glucose", e.extreme.mgdl))
                        .foregroundStyle(e.kind.color)
                        .symbolSize(30)
                    if let t = sinceReach, t >= 0, t < 0.9 {
                        // Ring that bursts off the extreme.
                        PointMark(x: .value("Time", e.extreme.date), y: .value("Glucose", e.extreme.mgdl))
                            .symbol(Circle().strokeBorder(lineWidth: 1.5))
                            .symbolSize(30 + t * 500)
                            .foregroundStyle(e.kind.color.opacity(1 - t / 0.9))
                    }
                } else if let head = points.last {
                    // The pen.
                    PointMark(x: .value("Time", head.date), y: .value("Glucose", head.mgdl))
                        .foregroundStyle(.white)
                        .symbolSize(18)
                }
            }
            .chartBackground { proxy in
                ChartZonePatterns(proxy: proxy, low: e.kind == .low ? limit : nil, high: e.kind == .high ? limit : nil)
            }
            .chartXScale(domain: from...max(to, from.addingTimeInterval(60)))
            .chartYScale(domain: domain)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 34)
            .clipped()
            .accessibilityHidden(true)
            HStack(spacing: 4) {
                Text(e.ongoing ? "Since \(time(e.start)) · \(ReadingGaps.label(e.length))"
                               : "\(time(e.start))–\(time(e.end)) · \(ReadingGaps.label(e.length))")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !reduceMotion {
                    Image(systemName: playing ? "waveform" : "play.circle.fill")
                        .scaledFont(size: 11)
                        .foregroundStyle(playing ? e.kind.color : .secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(e.kind.color.opacity(0.1)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(e.kind.name), \(e.kind == .low ? L("lowest") : L("highest")) \(unit.format(e.extreme.mgdl)) \(unit.label)")
        .accessibilityValue(e.ongoing ? "Since \(time(e.start)), still going"
                                      : "From \(time(e.start)) to \(time(e.end)), \(ReadingGaps.label(e.length))")
    }
}

// MARK: - Low treatments

/// How long treated lows usually take; opens the list. Hidden until there's one.
struct TreatmentsCard: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        if let snapshot = store.snapshot {
            let items = treatmentItems(store, low: snapshot.targetLow)
            if !items.isEmpty {
                NavigationLink(destination: TreatmentHistoryView()) {
                    HStack(spacing: 6) {
                        Image(systemName: "cross.case.fill").foregroundStyle(GlucoseRange.low.color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Low treatments").scaledFont(size: 13, weight: .bold, design: .rounded)
                            Text(TreatmentHistory.typicalMinutes(items).map { "Usually back in \($0) min" }
                                 ?? "\(items.count) logged")
                                .scaledFont(size: 10)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").scaledFont(size: 10, weight: .bold).foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .cardSurface()
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Treatments while readings are still kept (14 days), newest first.
@MainActor
func treatmentItems(_ store: GlucoseStore, low: Double) -> [TreatmentHistory.Item] {
    let since = store.timeline.first?.date ?? .now
    return TreatmentHistory.items(store.events, readings: store.timeline, low: low, now: .now)
        .filter { $0.date >= since }
}

struct TreatmentHistoryView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        ScrollView {
            if let snapshot = store.snapshot {
                let items = treatmentItems(store, low: snapshot.targetLow)
                VStack(alignment: .leading, spacing: 8) {
                    if let typical = TreatmentHistory.typicalMinutes(items) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(typical)")
                                .scaledFont(size: 30, weight: .heavy, design: .rounded)
                                .foregroundStyle(GlucoseRange.inRange.color.gradient)
                            Text("min to get back in range, typically")
                                .scaledFont(size: 10, weight: .semibold)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    let week = LowHistory.treatments(events: store.events, readings: store.timeline, low: snapshot.targetLow)
                    if let follow = LowHistory.followThrough(week, high: snapshot.targetHigh),
                       let text = follow.text(high: snapshot.targetHigh, unit: store.unit) {
                        FollowThroughCard(follow: follow, text: text)
                    }
                    ForEach(items, id: \.date) { item in
                        TreatmentRow(item: item, readings: store.timeline, unit: store.unit, low: snapshot.targetLow)
                    }
                }
            }
        }
        .navigationTitle("Treatments")
    }
}

private struct TreatmentRow: View {
    let item: TreatmentHistory.Item
    let readings: [GlucoseReading]
    let unit: GlucoseUnit
    let low: Double

    var body: some View {
        let from = item.date.addingTimeInterval(-15 * 60)
        let to = (item.backInRange ?? item.date.addingTimeInterval(45 * 60)).addingTimeInterval(20 * 60)
        let points = readings.filter { $0.date >= from && $0.date <= to }
        let values = points.map(\.mgdl) + [low]
        let domain = ((values.min() ?? low) - 8)...((values.max() ?? low) + 8)
        let green = GlucoseRange.inRange.color
        let when = item.date.formatted(.dateTime.weekday(.abbreviated).hour().minute())

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(item.carbs.map { "\(Int($0)) g" } ?? L("Treated"))
                    .scaledFont(size: 10, weight: .heavy, design: .rounded)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(LoggedEvent.Kind.meal.color))
                    .foregroundStyle(.black)
                Text(when).scaledFont(size: 10).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let minutes = item.minutes {
                    Text("\(minutes) min")
                        .scaledFont(size: 14, weight: .heavy, design: .rounded)
                        .foregroundStyle(green)
                } else if item.recovering {
                    Text("Recovering").scaledFont(size: 10, weight: .bold).foregroundStyle(.yellow)
                }
            }
            if points.count >= 2 {
                Chart {
                    RuleMark(y: .value("Low", low))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .foregroundStyle(GlucoseRange.low.color.opacity(0.7))
                    // The climb back, shaded from treating to back in range.
                    RectangleMark(xStart: .value("Treated", item.date),
                                  xEnd: .value("Back", item.backInRange ?? to),
                                  yStart: .value("Bottom", domain.lowerBound), yEnd: .value("Top", domain.upperBound))
                        .foregroundStyle(green.opacity(0.1))
                    ForEach(Array(ReadingGaps.segments(points).enumerated()), id: \.offset) { i, segment in
                        ForEach(segment, id: \.date) { r in
                            LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl),
                                     series: .value("Series", "s\(i)"))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        }
                    }
                    RuleMark(x: .value("Treated", item.date))
                        .foregroundStyle(LoggedEvent.Kind.meal.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    if let back = item.backInRange, let r = ChartLayers.reading(near: back, in: points, within: 60) {
                        PointMark(x: .value("Time", back), y: .value("Glucose", r.mgdl))
                            .foregroundStyle(green)
                            .symbolSize(30)
                    }
                }
                .chartXScale(domain: from...to)
                .chartYScale(domain: domain)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 34)
                .clipped()
                .accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                if let start = item.start { Text("From \(unit.format(start))") }
                if let lowest = item.lowest, lowest < (item.start ?? .infinity) { Text("lowest \(unit.format(lowest))") }
                if item.repeated {
                    Label("2nd needed", systemImage: "arrow.clockwise").foregroundStyle(.orange)
                }
            }
            .scaledFont(size: 9)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(8)
        .cardSurface(cornerRadius: 12, opacity: 0.06)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Treated \(when)\(item.carbs.map { " with \(Int($0)) grams" } ?? "")")
        .accessibilityValue(item.minutes.map { L("Back in range after \($0) minutes") + (item.repeated ? L(". A second treatment followed.") : "") }
                            ?? (item.recovering ? L("Still recovering") : L("Didn't reach range within 2 hours")))
    }
}

// MARK: - Low-free streak

/// Time since the last low, with a ring filling toward the next milestone.
struct LowFreeCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var archive: [GlucoseReading] = []
    @State private var fill = 0.0

    var body: some View {
        card.task { await loadArchive() }
    }

    @ViewBuilder
    private var card: some View {
        if let snapshot = store.snapshot,
           let run = LowFree.run(GlucoseStats.bucketed(archive + store.timeline), low: snapshot.targetLow,
                                 now: snapshot.current.date),
           run.length >= 3600 {
            let next = run.next
            let tint = Color(red: 0.45, green: 0.85, blue: 1)
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.white.opacity(0.12), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: fill)
                        .stroke(tint.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "shield.lefthalf.filled")
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(tint)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline(run))
                        .scaledFont(size: 15, weight: .bold, design: .rounded)
                    Text("without a low")
                        .scaledFont(size: 11)
                        .foregroundStyle(.secondary)
                    Text(plural(Int(next.days), "Next: 1 day", "Next: \(Int(next.days)) days"))
                        .scaledFont(size: 9)
                        .foregroundStyle(tint.opacity(0.8))
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .cardSurface()
            .playWhenSeen(pageVisible: visible) {
                fill = 0
                if reduceMotion { fill = next.progress } else {
                    withAnimation(.easeOut(duration: 1.1).delay(0.15)) { fill = next.progress }
                }
            }
            .onChange(of: next.progress) { _, p in fill = p }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(headline(run)) without a low")
            .accessibilityValue("Next milestone \(Int(next.days)) days")
        }
    }

    private func headline(_ run: LowFree.Run) -> String {
        let plus = run.atLeast ? "+" : ""
        if run.days >= 1 { return run.days == 1 ? L("1 day\(plus)") : L("\(run.days) days\(plus)") }
        return "\(run.hours)h\(plus)"
    }

    private func loadArchive() async {
        guard archive.isEmpty else { return }
        let recent = store.history
        archive = await Task.detached { HistoryStore.slots(days: HistoryStore.archiveDays, recent: recent) }.value
    }
}

// MARK: - Day-end celebration

struct DayEndCheer: Equatable {
    let day: String
    let reason: DayEnd.Reason
}

/// Confetti and yesterday's result, on the first open after a good day.
struct DayEndBurst: View {
    let cheer: DayEndCheer
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var shown = false

    static let length: TimeInterval = 5

    var body: some View {
        ZStack {
            Color.black.opacity(0.88)
            if !reduceMotion, let start {
                TimelineView(.animation) { context in
                    Confetti(elapsed: context.date.timeIntervalSince(start))
                }
            }
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .scaledFont(size: 34, weight: .bold)
                    .foregroundStyle(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom))
                    .symbolEffect(.bounce, value: shown)
                Text("Yesterday")
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(.secondary)
                Text(title)
                    .scaledFont(size: 17, weight: .heavy, design: .rounded)
                    .multilineTextAlignment(.center)
                Text(detail)
                    .scaledFont(size: 11)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
            .scaleEffect(shown ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Yesterday: \(title). \(detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Continue", onDone)
        .task {
            WKInterfaceDevice.current().play(.success)
            start = .now
            if reduceMotion { shown = true } else {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { shown = true }
            }
            try? await Task.sleep(for: .seconds(Self.length))
            if !Task.isCancelled { onDone() }
        }
    }

    private var symbol: String {
        switch cheer.reason {
        case .goal(_, true): "star.circle.fill"
        case .goal: "trophy.fill"
        case .noLows: "shield.lefthalf.filled"
        }
    }

    private var title: String {
        switch cheer.reason {
        case .goal(let p, _): L("\(p)% in range")
        case .noLows: L("No lows all day")
        }
    }

    private var detail: String {
        switch cheer.reason {
        case .goal(_, true): L("Goal met, and not a single low.")
        case .goal: L("Goal met. Nice work.")
        case .noLows(let p): L("\(p)% in range, and steady at the bottom.")
        }
    }
}

/// Pieces thrown up from the bottom, falling back under gravity.
private struct Confetti: View {
    let elapsed: TimeInterval

    private struct Piece {
        let x: Double, vx: Double, vy: Double, spin: Double, color: Color, wide: Bool
    }

    private static let pieces: [Piece] = {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        let colors: [Color] = [.yellow, .orange, .green, .mint, .cyan, .pink]
        return (0..<44).map { i in
            Piece(x: next(), vx: (next() - 0.5) * 0.5, vy: 0.9 + next() * 0.6,
                  spin: (next() - 0.5) * 14, color: colors[i % colors.count], wide: next() > 0.5)
        }
    }()

    var body: some View {
        Canvas { ctx, size in
            let t = elapsed
            guard t < 3.2 else { return }
            let fade = t > 2.4 ? max(0, 1 - (t - 2.4) / 0.8) : 1
            for p in Self.pieces {
                // Height fractions per second; gravity pulls them back down.
                let x = (p.x + p.vx * t) * size.width
                let y = size.height * (1.05 - (p.vy * t - 0.55 * t * t))
                var piece = ctx
                piece.opacity = fade
                piece.translateBy(x: x, y: y)
                piece.rotate(by: .radians(p.spin * t))
                let rect = p.wide ? CGRect(x: -3, y: -1.5, width: 6, height: 3) : CGRect(x: -2, y: -2, width: 4, height: 4)
                piece.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(p.color))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Day story

/// Today as a timeline, newest first: lows, highs and everything logged,
/// each with a small chart of what glucose did around it.
struct TodayStoryView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        ScrollView {
            if let snapshot = store.snapshot {
                let now = snapshot.current.date
                let items = DayStory.items(events: store.events,
                                           episodes: todaysEpisodes(store.timeline, snapshot: snapshot, now: now),
                                           day: now, now: max(now, .now))
                if items.isEmpty {
                    Text("Nothing logged and no lows or highs yet today.")
                        .scaledFont(size: 12)
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            StoryRow(item: item, snapshot: snapshot, last: i == items.count - 1)
                        }
                    }
                }
            }
        }
        .navigationTitle("Today")
    }
}

private struct StoryRow: View {
    let item: DayStory.Item
    let snapshot: GlucoseSnapshot
    let last: Bool
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let unit = store.unit
        let window = DayStory.window(item)
        let points = store.timeline.filter { $0.date >= window.start && $0.date <= window.end }
        HStack(alignment: .top, spacing: 6) {
            // The timeline's spine, with this item's dot.
            VStack(spacing: 0) {
                Image(systemName: symbol)
                    .scaledFont(size: 8, weight: .bold)
                    .foregroundStyle(.black)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(color))
                if !last {
                    Rectangle().fill(.white.opacity(0.18)).frame(width: 1.5).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .scaledFont(size: 12, weight: .bold, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 2)
                    Text(item.date, format: .dateTime.hour().minute())
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                }
                if let detail {
                    Text(detail)
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if points.count >= 2 {
                    chart(points, window: window, unit: unit)
                        .frame(height: 34)
                        .padding(.top, 1)
                }
            }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(item.date.formatted(date: .omitted, time: .shortened))")
        .accessibilityValue(detail ?? "")
    }

    private func chart(_ points: [GlucoseReading], window: DateInterval, unit: GlucoseUnit) -> some View {
        let low = unit.convert(snapshot.targetLow), high = unit.convert(snapshot.targetHigh)
        let values = points.map { unit.convert($0.mgdl) }
        let lo = min(values.min() ?? low, low), hi = max(values.max() ?? high, high)
        return Chart {
            RectangleMark(yStart: .value("Low", low), yEnd: .value("High", high))
                .foregroundStyle(GlucoseRange.inRange.color.opacity(0.12))
            switch item.kind {
            case .event(let e):
                RuleMark(x: .value("At", e.date))
                    .foregroundStyle(e.kind.color.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
            case .episode(let e):
                RectangleMark(xStart: .value("From", e.start), xEnd: .value("To", e.end))
                    .foregroundStyle(e.kind.color.opacity(0.18))
            }
            ForEach(ReadingGaps.segments(points).indices, id: \.self) { i in
                let segment = ReadingGaps.segments(points)[i]
                ForEach(segment, id: \.date) { r in
                    LineMark(x: .value("Time", r.date), y: .value("Glucose", unit.convert(r.mgdl)),
                             series: .value("Series", "s\(i)"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .foregroundStyle(rangeGradient(segment.map { unit.convert($0.mgdl) }, low: low, high: high))
                }
            }
        }
        .chartXScale(domain: window.start...max(window.end, window.start.addingTimeInterval(60)))
        .chartYScale(domain: (lo - 8)...(hi + 8))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .clipped()
    }

    private var symbol: String {
        switch item.kind {
        case .event(let e): TreatmentHistory.isTreatment(e) ? "cross.case.fill" : e.kind.symbol
        case .episode(let e): e.kind == .low ? "arrow.down" : "arrow.up"
        }
    }

    private var color: Color {
        switch item.kind {
        case .event(let e): TreatmentHistory.isTreatment(e) ? GlucoseRange.low.color : e.kind.color
        case .episode(let e): e.kind.color
        }
    }

    private var title: String {
        switch item.kind {
        case .event(let e):
            if TreatmentHistory.isTreatment(e) { return L("Low treatment") }
            return e.kind == .note ? L("Note") : "\(e.kind.name) · \(e.detail)"
        case .episode(let e):
            return "\(e.kind.name) · \(ReadingGaps.label(e.length))\(e.ongoing ? L(" so far") : "")"
        }
    }

    private var detail: String? {
        let unit = store.unit
        switch item.kind {
        case .event(let e):
            if e.kind == .note { return e.text }
            if TreatmentHistory.isTreatment(e) { return e.amount.map { L("\(Int($0)) g fast carbs") } }
            // What it did over the next two hours.
            let after = store.timeline.filter { $0.date >= e.date && $0.date <= e.date.addingTimeInterval(2 * 3600) }
            guard let first = after.first, after.count >= 3,
                  after.last!.date.timeIntervalSince(e.date) >= 45 * 60 else { return nil }
            if e.kind == .meal, let peak = after.max(by: { $0.mgdl < $1.mgdl }) {
                let rise = peak.mgdl - first.mgdl
                return L("Rose \(unit.format(max(rise, 0))) to \(unit.format(peak.mgdl)) by \(peak.date.formatted(date: .omitted, time: .shortened))")
            }
            if let lowest = after.min(by: { $0.mgdl < $1.mgdl }) {
                return L("From \(unit.format(first.mgdl)), lowest \(unit.format(lowest.mgdl)) after")
            }
            return nil
        case .episode(let e):
            return "\(e.kind == .low ? L("Lowest") : L("Highest")) \(unit.format(e.extreme.mgdl)) \(unit.label)"
        }
    }
}

// MARK: - Clock chart

/// Today drawn around a 24-hour clock: midnight at the top, higher glucose
/// further out, the target range as a green ring. Tap for yesterday.
struct ClockCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var yesterday = false
    @State private var progress = 0.0

    var body: some View {
        if let snapshot = store.snapshot {
            let calendar = Calendar.current
            let now = snapshot.current.date
            let dayStart = calendar.startOfDay(for: yesterday ? now.addingTimeInterval(-86_400) : now)
            let dayEnd = dayStart.addingTimeInterval(86_400)
            let readings = store.timeline.filter { $0.date >= dayStart && $0.date < dayEnd }
            let slots = GlucoseStats.bucketed(readings)
            let share = slots.isEmpty ? nil
                : Double(slots.filter { $0.mgdl >= snapshot.targetLow && $0.mgdl <= snapshot.targetHigh }.count) / Double(slots.count)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "clock.fill").foregroundStyle(.teal)
                    Text(yesterday ? "Yesterday" : "Around the clock")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                ZStack {
                    ClockFace(readings: readings, low: snapshot.targetLow, high: snapshot.targetHigh,
                              now: yesterday ? nil : now, progress: progress)
                    VStack(spacing: -2) {
                        Text(share.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                            .scaledFont(size: 17, weight: .heavy, design: .rounded)
                            .foregroundStyle(GlucoseRange.inRange.color)
                        Text("in range").scaledFont(size: 8).foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                Text(yesterday ? "Tap for today" : "Tap for yesterday")
                    .scaledFont(size: 9).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(8)
            .cardSurface()
            .contentShape(Rectangle())
            .onTapGesture {
                yesterday.toggle()
                draw()
            }
            // Nearly a screen tall, so 80% in view is rarely reached.
            .playWhenSeen(pageVisible: visible, threshold: 0.4) { draw() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(yesterday ? "Yesterday around the clock" : "Today around the clock")
            .accessibilityValue(share.map { "\(Int(($0 * 100).rounded())) percent in range" } ?? "No readings")
            .accessibilityChartDescriptor(GlucoseAudioGraph(title: yesterday ? L("Yesterday") : L("Today"), points: readings,
                                                            unit: store.unit, low: snapshot.targetLow,
                                                            high: snapshot.targetHigh))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(yesterday ? "Shows today" : "Shows yesterday")
        }
    }

    private func draw() {
        if reduceMotion { progress = 1; return }
        progress = 0
        withAnimation(.easeInOut(duration: 1.2)) { progress = 1 }
    }
}

/// The clock itself; `progress` sweeps the line in from midnight.
private struct ClockFace: View, Animatable {
    let readings: [GlucoseReading]
    let low: Double
    let high: Double
    /// Draws the hand; nil for a finished day.
    let now: Date?
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = side / 2 - 14
            let inner = side * 0.2
            let r = { (mgdl: Double) in inner + (outer - inner) * ClockChart.radius(mgdl) }

            // Target ring.
            var ring = Path()
            ring.addArc(center: center, radius: r(high), startAngle: .zero, endAngle: .degrees(360), clockwise: false)
            ring.addArc(center: center, radius: r(low), startAngle: .degrees(360), endAngle: .zero, clockwise: true)
            ctx.fill(ring, with: .color(GlucoseRange.inRange.color.opacity(0.14)), style: FillStyle(eoFill: true))
            ctx.stroke(Path(ellipseIn: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2)),
                       with: .color(.white.opacity(0.1)), lineWidth: 1)

            // Hour ticks, longer every six hours, with labels.
            for h in 0..<24 {
                let a = Double(h) / 24 * 2 * .pi
                let major = h % 6 == 0
                var tick = Path()
                tick.move(to: ClockChart.point(angle: a, radius: outer + 1, center: center))
                tick.addLine(to: ClockChart.point(angle: a, radius: outer + (major ? 4 : 3), center: center))
                ctx.stroke(tick, with: .color(.white.opacity(major ? 0.5 : 0.2)), lineWidth: major ? 1.5 : 1)
                if major {
                    let label = Text("\(h)").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                    ctx.draw(label, at: ClockChart.point(angle: a, radius: outer + 9, center: center))
                }
            }

            // Hand at the current time.
            if let now {
                let a = ClockChart.angle(now)
                var hand = Path()
                hand.move(to: center)
                hand.addLine(to: ClockChart.point(angle: a, radius: outer, center: center))
                ctx.stroke(hand, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }

            // The day's line, broken at sensor gaps, coloured by range.
            let sorted = readings.sorted { $0.date < $1.date }
            guard let first = sorted.first, let last = sorted.last else { return }
            let cutoff = first.date.addingTimeInterval(last.date.timeIntervalSince(first.date) * progress)
            for segment in ReadingGaps.segments(sorted) {
                for (a, b) in zip(segment, segment.dropFirst()) where b.date <= cutoff {
                    var line = Path()
                    line.move(to: ClockChart.point(angle: ClockChart.angle(a.date), radius: r(a.mgdl), center: center))
                    line.addLine(to: ClockChart.point(angle: ClockChart.angle(b.date), radius: r(b.mgdl), center: center))
                    let range = GlucoseRange((a.mgdl + b.mgdl) / 2, low: low, high: high)
                    ctx.stroke(line, with: .color(range.color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                }
            }
            if now != nil, progress >= 1 {
                let p = ClockChart.point(angle: ClockChart.angle(last.date), radius: r(last.mgdl), center: center)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(.white))
            }
        }
    }
}

// MARK: - Badges

/// Medals for milestones reached in the stored history. Earned ones are drawn
/// in bronze, silver or gold and pop in when the card comes into view; the
/// rest are faint outlines with what it takes.
struct BadgesCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var earned: [Badge: Date] = [:]
    @State private var shown = false
    /// Bumped whenever the medals pop in: a streak of light crosses each earned one.
    @State private var gleam = 0
    /// The medal tapped, for its detail sheet.
    @State private var selected: Badge?

    // Always drawn (locked until the history loads), so the load task runs.
    var body: some View {
        card.task(id: store.snapshot?.current.date) { await load() }
    }

    @ViewBuilder
    private var card: some View {
        Group {
            let next = Badge.allCases.first { earned[$0] == nil }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Badges")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                    Spacer(minLength: 0)
                    Text("\(earned.count) of \(Badge.allCases.count)")
                        .scaledFont(size: 11, weight: .semibold, design: .rounded)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 6) {
                    ForEach(Array(Badge.allCases.enumerated()), id: \.element) { i, badge in
                        let has = earned[badge] != nil
                        Button { selected = badge } label: {
                            Medal(badge: badge, earned: has)
                                .shimmerSweep(trigger: has ? gleam : 0, delay: 0.35 + Double(i) * 0.08, duration: 0.7)
                                .frame(width: 34, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                            .scaleEffect(has && !shown ? 0.3 : 1)
                            .opacity(has && !shown ? 0 : 1)
                            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.55)
                                .delay(Double(i) * 0.06), value: shown)
                            .accessibilityElement()
                            .accessibilityLabel(badge.title)
                            .accessibilityValue(has ? "Earned \(earned[badge]!.formatted(date: .abbreviated, time: .omitted))"
                                                : "Not yet. \(badge.goal)")
                            .accessibilityHint("Shows what the badge is for")
                    }
                }
                if let next {
                    Text("Next: \(next.goal)")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                } else {
                    Text("All earned. Well done.")
                        .scaledFont(size: 9, weight: .semibold)
                        .foregroundStyle(.yellow)
                }
            }
            .padding(8)
            .cardSurface()
            .sheet(item: $selected) { badge in
                BadgeDetail(badge: badge, earnedOn: earned[badge])
            }
            .playWhenSeen(pageVisible: visible, threshold: 0.4) {
                shown = false
                if reduceMotion { shown = true } else {
                    withAnimation { shown = true }
                    gleam += 1
                }
            }
        }
    }

    private func load() async {
        guard let snapshot = store.snapshot else { return }
        let recent = store.history
        let low = snapshot.targetLow, high = snapshot.targetHigh
        let (startHour, endHour) = NightSummary.hours
        let sleeps = SleepLog.sleeps
        var result = await Task.detached {
            let slots = HistoryStore.slots(days: HistoryStore.archiveDays, recent: recent)
            return Badge.earned(Badge.days(slots, low: low, high: high, now: .now),
                                nights: Badge.nights(slots, low: low, high: high,
                                                     startHour: startHour, endHour: endHour, now: .now,
                                                     sleeps: sleeps))
        }.value
        #if DEBUG
        // BADGES_DEMO=n marks the first n badges earned, to see the medals.
        if let n = Int(ProcessInfo.processInfo.environment["BADGES_DEMO"] ?? "") {
            result = Dictionary(uniqueKeysWithValues: Badge.allCases.prefix(n).map { ($0, Date.now) })
        }
        #endif
        guard result != earned else { return }
        // Newly earned medals pop in.
        shown = false
        earned = result
        if reduceMotion { shown = true } else {
            withAnimation { shown = true }
            gleam += 1
        }
    }
}

/// A tapped badge: the medal large, what it is and what it takes.
private struct BadgeDetail: View {
    let badge: Badge
    let earnedOn: Date?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Medal(badge: badge, earned: earnedOn != nil)
                    .scaleEffect(1.8)
                    .frame(width: 70, height: 76)
                    .padding(.top, 4)
                Text(badge.title)
                    .scaledFont(size: 17, weight: .bold, design: .rounded)
                    .multilineTextAlignment(.center)
                Text("\(badge.tierName) · \(badge.goal)")
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(badge.about)
                    .scaledFont(size: 12)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let earnedOn {
                    Label("Earned \(earnedOn.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.seal.fill")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(GlucoseRange.inRange.color)
                } else {
                    Label("Not earned yet", systemImage: "lock.fill")
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
    }
}

/// A round medal on two ribbon tails, with the badge's symbol embossed.
private struct Medal: View {
    let badge: Badge
    let earned: Bool

    private var metal: [Color] {
        switch badge.tier {
        case .bronze: return [Color(red: 0.95, green: 0.65, blue: 0.4), Color(red: 0.6, green: 0.35, blue: 0.18)]
        case .silver: return [Color(white: 0.95), Color(white: 0.55)]
        case .gold: return [Color(red: 1, green: 0.88, blue: 0.4), Color(red: 0.8, green: 0.55, blue: 0.1)]
        }
    }

    var body: some View {
        VStack(spacing: -6) {
            ZStack {
                if earned {
                    Circle()
                        .fill(LinearGradient(colors: metal, startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle()
                        .strokeBorder(LinearGradient(colors: metal.reversed(), startPoint: .topLeading, endPoint: .bottomTrailing),
                                      lineWidth: 2.5)
                    Image(systemName: badge.symbol)
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(.black.opacity(0.55))
                } else {
                    Circle()
                        .strokeBorder(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                    Image(systemName: badge.symbol)
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.22))
                }
            }
            .frame(width: 30, height: 30)
            .zIndex(1)
            if earned {
                HStack(spacing: 2) {
                    Ribbon().fill(ribbonColor).frame(width: 7, height: 12).rotationEffect(.degrees(12))
                    Ribbon().fill(ribbonColor.opacity(0.8)).frame(width: 7, height: 12).rotationEffect(.degrees(-12))
                }
            } else {
                Color.clear.frame(width: 0, height: 12)
            }
        }
    }

    private var ribbonColor: Color {
        switch badge {
        case .lowFree7, .lowFree14: return Color(red: 0.45, green: 0.85, blue: 1)
        case .goodWeek, .greatWeek, .perfectDay: return GlucoseRange.inRange.color
        case .calmNight, .calmNights3, .lowFreeNights7: return .indigo
        default: return .purple
        }
    }
}

/// A ribbon tail with a notch cut into its end.
private struct Ribbon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.3))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Ridge plot

/// The last 14 days as stacked ridges, one row per day, oldest at the top and
/// today bold at the bottom. Calm days lie flat; wild ones rise into the row
/// above. Coloured by range: red below the target, yellow above.
struct RidgeCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @Environment(\.statsVisible) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    static let days = 14

    var body: some View {
        if let snapshot = store.snapshot {
            let rows = RidgePlot.rows(store.timeline, days: Self.days, now: snapshot.current.date)
            if rows.filter({ !$0.points.isEmpty }).count >= 3 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "mountain.2.fill").foregroundStyle(.indigo)
                        Text("\(Self.days) days")
                            .scaledFont(size: 13, weight: .bold, design: .rounded)
                        Spacer(minLength: 0)
                        Text("calm ↔ wild")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                    RidgePlot(rows: rows, low: snapshot.targetLow, high: snapshot.targetHigh,
                              theme: store.theme, progress: progress)
                        .frame(height: CGFloat(rows.count) * 9 + 30)
                    HStack {
                        Text("00").frame(maxWidth: .infinity, alignment: .leading)
                        Text("12").frame(maxWidth: .infinity)
                        Text("24").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .scaledFont(size: 8)
                    .foregroundStyle(.secondary)
                    .padding(.leading, RidgePlot.labelWidth)
                }
                .padding(8)
                .cardSurface()
                .playWhenSeen(pageVisible: visible, threshold: 0.4) {
                    progress = 0
                    if reduceMotion { progress = 1 } else {
                        withAnimation(.easeOut(duration: 1.4)) { progress = 1 }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Last \(Self.days) days, one ridge per day")
                .accessibilityValue(spoken(rows, low: snapshot.targetLow, high: snapshot.targetHigh))
            }
        }
    }

    /// Names the calmest and wildest day by their spread.
    private func spoken(_ rows: [RidgePlot.Row], low: Double, high: Double) -> String {
        let spreads = rows.compactMap { row -> (Date, Double)? in
            let v = row.points.map(\.mgdl)
            guard let lo = v.min(), let hi = v.max() else { return nil }
            return (row.day, hi - lo)
        }
        guard let calm = spreads.min(by: { $0.1 < $1.1 }), let wild = spreads.max(by: { $0.1 < $1.1 }) else { return "" }
        let f = Date.FormatStyle().weekday(.wide).day()
        return L("Calmest \(calm.0.formatted(f)), wildest \(wild.0.formatted(f))")
    }
}

/// Draws the ridges back to front, each one filled with black first so it
/// hides the ridges behind it, then washed and outlined in range colours.
struct RidgePlot: View, Animatable {
    struct Row: Identifiable {
        var id: Date { day }
        let day: Date
        /// Fraction of the day (0–1) and value, in time order.
        let points: [(x: Double, mgdl: Double)]
    }

    let rows: [Row]
    let low: Double
    let high: Double
    let theme: ColorTheme
    /// Rows appear top to bottom as this runs 0 → 1.
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static let labelWidth: CGFloat = 14
    /// How high a ridge rises at 300 mg/dL.
    static let amplitude: CGFloat = 30
    private static let floor = 40.0, ceiling = 300.0

    /// One row per day, oldest first, in 15-minute slots; a gap of over an
    /// hour breaks the line.
    static func rows(_ readings: [GlucoseReading], days: Int, now: Date,
                     calendar: Calendar = .current) -> [Row] {
        let today = calendar.startOfDay(for: now)
        let slots = GlucoseStats.bucketed(readings)
        return (0..<days).reversed().compactMap { back -> Row? in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            let end = day.addingTimeInterval(86_400)
            let points = slots.filter { $0.date >= day && $0.date < end }
                .sorted { $0.date < $1.date }
                .map { (x: $0.date.timeIntervalSince(day) / 86_400, mgdl: $0.mgdl) }
            return Row(day: day, points: points)
        }
    }

    var body: some View {
        Canvas { context, size in
            let plotWidth = size.width - Self.labelWidth
            let step = (size.height - Self.amplitude) / CGFloat(max(rows.count - 1, 1))
            let shown = progress * Double(rows.count)
            for (i, row) in rows.enumerated() {
                let appear = min(max(shown - Double(i), 0), 1)
                guard appear > 0 else { continue }
                let baseline = Self.amplitude + CGFloat(i) * step
                let isToday = i == rows.count - 1
                let y = { (v: Double) -> CGFloat in
                    let f = (min(max(v, Self.floor), Self.ceiling) - Self.floor) / (Self.ceiling - Self.floor)
                    // Rises as it appears.
                    return baseline - CGFloat(f) * Self.amplitude * CGFloat(appear)
                }
                let x = { (f: Double) in Self.labelWidth + CGFloat(f) * plotWidth }

                // Day label: weekday initial, "T" bold for today.
                let label = row.day.formatted(.dateTime.weekday(.narrow))
                context.draw(Text(label).font(.system(size: 7, weight: isToday ? .heavy : .medium))
                                .foregroundStyle(isToday ? Color.white : Color.white.opacity(0.4)),
                             at: CGPoint(x: Self.labelWidth / 2, y: baseline - 3))

                // Faint baseline so empty days still read as a row.
                var base = Path()
                base.move(to: CGPoint(x: x(0), y: baseline))
                base.addLine(to: CGPoint(x: x(1), y: baseline))
                context.stroke(base, with: .color(.white.opacity(0.1)), lineWidth: 0.5)

                // Colours by value: the gradient runs over the row's full
                // height, so every row bands at the same values.
                let stop = { (v: Double) in (v - Self.floor) / (Self.ceiling - Self.floor) }
                let lo = stop(low), hi = stop(high)
                let gradient = Gradient(stops: [
                    .init(color: theme.low, location: 0),
                    .init(color: theme.low, location: max(0, lo - 0.01)),
                    .init(color: theme.inRange, location: lo + 0.01),
                    .init(color: theme.inRange, location: hi - 0.01),
                    .init(color: theme.high, location: min(1, hi + 0.01)),
                    .init(color: theme.high, location: 1),
                ])
                let shading = GraphicsContext.Shading.linearGradient(
                    gradient, startPoint: CGPoint(x: 0, y: baseline),
                    endPoint: CGPoint(x: 0, y: baseline - Self.amplitude * CGFloat(max(appear, 0.01))))

                for segment in Self.segments(row.points) {
                    guard let first = segment.first, let last = segment.last else { continue }
                    var line = Path()
                    line.move(to: CGPoint(x: x(first.x), y: y(first.mgdl)))
                    for p in segment.dropFirst() { line.addLine(to: CGPoint(x: x(p.x), y: y(p.mgdl))) }
                    var area = line
                    area.addLine(to: CGPoint(x: x(last.x), y: baseline))
                    area.addLine(to: CGPoint(x: x(first.x), y: baseline))
                    area.closeSubpath()
                    context.fill(area, with: .color(.black))
                    // Value-coloured wash that fades out toward the baseline,
                    // so the bottom of every ridge doesn't read as "low".
                    var layer = context
                    layer.opacity = isToday ? 0.5 : 0.32
                    layer.drawLayer { wash in
                        wash.fill(area, with: shading)
                        wash.blendMode = .destinationIn
                        wash.fill(area, with: .linearGradient(
                            Gradient(stops: [.init(color: .white, location: 0),
                                             .init(color: .white, location: 0.45),
                                             .init(color: .clear, location: 1)]),
                            startPoint: CGPoint(x: 0, y: baseline - Self.amplitude * CGFloat(max(appear, 0.01))),
                            endPoint: CGPoint(x: 0, y: baseline)))
                    }
                    context.stroke(line, with: shading,
                                   style: StrokeStyle(lineWidth: isToday ? 1.6 : 1, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Splits where readings are more than an hour apart.
    static func segments(_ points: [(x: Double, mgdl: Double)]) -> [[(x: Double, mgdl: Double)]] {
        var result: [[(x: Double, mgdl: Double)]] = []
        var current: [(x: Double, mgdl: Double)] = []
        for p in points {
            if let last = current.last, p.x - last.x > 1.0 / 24 {
                if current.count > 1 { result.append(current) }
                current = []
            }
            current.append(p)
        }
        if current.count > 1 { result.append(current) }
        return result
    }
}

// MARK: - First-run tour

enum FirstRunTour {
    static let key = "tour.pending"
    /// Set after a sign-in from the sign-in page; cleared when the tour ends.
    static var pending: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Three short cards after the first sign-in: the dial, the forecast, the pages.
struct TourOverlay: View {
    let onDone: () -> Void
    @State private var step: Int = {
        #if DEBUG
        // TOUR_DEMO=2 or 3 opens on that card, for screenshots.
        if let n = Int(ProcessInfo.processInfo.environment["TOUR_DEMO"] ?? ""), (1...3).contains(n) { return n - 1 }
        #endif
        return 0
    }()

    private struct Card {
        let title: String
        let text: String
    }

    private let cards = [
        Card(title: L("Your dial"), text: L("The white dot is your latest reading. Green is your target range.")),
        Card(title: L("Where it's heading"), text: L("The dotted arc shows where the next 30 minutes are heading.")),
        Card(title: L("More pages"), text: L("Turn the Crown for History, Stats and Patterns.")),
    ]

    var body: some View {
        ScrollView {
        VStack(spacing: 6) {
            illustration
                .scaleEffect(0.8)
                .frame(height: 44)
                .accessibilityHidden(true)
            Text(cards[step].title)
                .scaledFont(size: 15, weight: .heavy, design: .rounded)
            Text(cards[step].text)
                .scaledFont(size: 12, weight: .medium, design: .rounded)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                // Progress through the three cards.
                ForEach(cards.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == step ? Color.white : .white.opacity(0.25))
                        .frame(width: i == step ? 14 : 6, height: 6)
                }
            }
            .accessibilityHidden(true)
            Button {
                if step < cards.count - 1 {
                    withAnimation(.snappy) { step += 1 }
                } else {
                    onDone()
                }
            } label: {
                Text(step < cards.count - 1 ? "Next" : "Got it")
                    .bold()
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(GlucoseRange.inRange.color)
            .foregroundStyle(.black)
            if step < cards.count - 1 {
                Button("Skip", action: onDone)
                    .buttonStyle(.plain)
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppBackground(glow: GlucoseRange.inRange.color.opacity(0.6)).ignoresSafeArea())
        .contentTransition(.opacity)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var illustration: some View {
        switch step {
        case 0:
            // The app's mark with the reading's white dot in the green part.
            AppMark()
                .overlay {
                    Circle().fill(.white).frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: 23.7)
                        .rotationEffect(.degrees(135 + 0.35 * 360))
                }
                .frame(width: 54, height: 54)
        case 1:
            // A slice of the dial with the forecast's dotted arc and hollow ring.
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(.white.opacity(0.15), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0.38, to: 0.55)
                    .stroke(Color.yellow, style: StrokeStyle(lineWidth: 2, dash: [2, 3]))
                    .rotationEffect(.degrees(135))
                    .padding(-7)
                Circle().fill(.white).frame(width: 10, height: 10)
                    .offset(x: 24).rotationEffect(.degrees(135 + 0.38 * 360))
                Circle().strokeBorder(Color.yellow, lineWidth: 2).frame(width: 10, height: 10)
                    .offset(x: 24).rotationEffect(.degrees(135 + 0.55 * 360))
            }
            .frame(width: 54, height: 54)
        default:
            HStack(spacing: 10) {
                VStack(spacing: 4) {
                    ForEach(0..<4) { i in
                        Circle().fill(.white.opacity(i == 0 ? 1 : 0.35)).frame(width: 7, height: 7)
                    }
                }
                Image(systemName: "arrow.up")
                    .scaledFont(size: 26, weight: .heavy)
                    .foregroundStyle(GlucoseRange.inRange.color)
                    .symbolEffect(.bounce, options: .repeat(2), value: step)
            }
        }
    }
}
