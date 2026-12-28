import SwiftUI
import WatchKit

// MARK: - Safe to drive?

/// The answer, big, with the reading and where it's heading. From the Control
/// Center button, or glucosewatch://drive.
struct DriveCheckView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var refreshing = false

    var body: some View {
        let check = DriveCheck.check(current: store.snapshot?.current, recent: store.history,
                                     risk: store.snapshot.map { LowRisk.at($0.current.date) } ?? .none,
                                     unit: store.unit)
        let tint = color(check.verdict)
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: symbol(check.verdict))
                    .scaledFont(size: 34, weight: .bold)
                    .foregroundStyle(tint.gradient)
                    .symbolEffect(.bounce, value: check.verdict)
                Text(check.title)
                    .scaledFont(size: 20, weight: .heavy, design: .rounded)
                    .foregroundStyle(tint)
                if let mgdl = check.mgdl {
                    HStack(spacing: 6) {
                        Text(store.unit.format(mgdl))
                            .scaledFont(size: 16, weight: .bold, design: .rounded)
                        if let in30 = check.in30 {
                            Image(systemName: "arrow.right").scaledFont(size: 10, weight: .bold).foregroundStyle(.secondary)
                            Text("~\(store.unit.format(in30)) in 30 min")
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                }
                Text(check.detail)
                    .scaledFont(size: 12)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    refreshing = true
                    Task {
                        await store.refresh(force: true)
                        refreshing = false
                        WKInterfaceDevice.current().play(.click)
                    }
                } label: {
                    Label(refreshing ? "Checking…" : "Check again", systemImage: "arrow.clockwise")
                        .scaledFont(size: 13, weight: .semibold)
                        .frame(maxWidth: .infinity)
                }
                .disabled(refreshing)
                Text("Uses \(store.unit.format(DriveCheck.floor)) \(store.unit.label) as the floor. Your own rules and how you feel come first.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
        .pageTitle(L("Drive check"), icon: "car.fill", color: tint, back: true)
        .onAppear { WKInterfaceDevice.current().play(check.verdict == .ok ? .success : .directionDown) }
    }

    private func color(_ v: DriveCheck.Verdict) -> Color {
        switch v {
        case .ok: return GlucoseRange.inRange.color
        case .checkFirst: return .orange
        case .wait: return GlucoseRange.low.color
        case .noData: return .gray
        }
    }

    private func symbol(_ v: DriveCheck.Verdict) -> String {
        switch v {
        case .ok: return "checkmark.circle.fill"
        case .checkFirst: return "exclamationmark.triangle.fill"
        case .wait: return "hand.raised.fill"
        case .noData: return "antenna.radiowaves.left.and.right.slash"
        }
    }
}

// MARK: - While you were away

/// Shown on coming back after a few hours: what happened in the meantime.
struct AwayOverlay: View {
    let summary: AwaySummary
    let unit: GlucoseUnit
    /// Whose readings, when more than one person is followed.
    let name: String?
    let onDone: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var progress = 0.0

    static let duration: TimeInterval = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(.teal)
                Text(name.map { "\($0) · last \(hoursText)" } ?? "Last \(hoursText)")
                    .scaledFont(size: 13, weight: .heavy, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(summary.headline)
                .scaledFont(size: 20, weight: .heavy, design: .rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(summary.lows > 0 ? GlucoseRange.low.color : summary.inRange >= 0.7 ? GlucoseRange.inRange.color : .orange)
            row(L("In range"), L("\(Int((summary.inRange * 100).rounded()))%"))
            row(L("Average"), "\(unit.format(summary.mean)) \(unit.label)")
            if let lowest = summary.lowest {
                row(L("Lowest"), L("\(unit.format(lowest.mgdl)) at \(lowest.date.formatted(date: .omitted, time: .shortened))"),
                    color: GlucoseRange.low.color)
            }
            if let highest = summary.highest {
                row(L("Highest"), L("\(unit.format(highest.mgdl)) at \(highest.date.formatted(date: .omitted, time: .shortened))"),
                    color: GlucoseRange.high.color)
            }
            if summary.treated > 0 {
                row(L("Treated"), summary.treated == 1 ? L("1 low") : L("\(summary.treated) lows"))
            }
            if !voiceOver {
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.6)).frame(width: geo.size.width * (1 - progress))
                        }
                }
                .frame(height: 3)
                .padding(.top, 2)
            }
            Text(voiceOver ? "Double-tap to continue" : "Tap to continue")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Continue", onDone)
        .task {
            guard !voiceOver else { return }
            withAnimation(.linear(duration: Self.duration)) { progress = 1 }
            try? await Task.sleep(for: .seconds(Self.duration))
            if !Task.isCancelled { onDone() }
        }
    }

    private var hoursText: String {
        let h = Int(summary.hours.rounded())
        return h == 1 ? L("hour") : L("\(h) hours")
    }

    private func row(_ name: String, _ value: String, color: Color = .primary) -> some View {
        HStack {
            Text(name).scaledFont(size: 12).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).scaledFont(size: 13, weight: .bold, design: .rounded).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .monospacedDigit()
    }
}

// MARK: - Alert review

/// The last 7 days of alerts: a week at a glance, what fired, when, and what to change.
struct AlertReviewView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var review: AlertReview?
    @State private var loaded = false
    @State private var heart: LowHeartRate.Finding?

    private static let lowColor = GlucoseRange.low.color
    private static let highColor = GlucoseRange.high.color

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let review {
                    overview(review)
                    breakdown(review)
                    timing(review)
                    if let heart { heartCard(heart) }
                    tips(review)
                    Text("A summary also arrives with the weekly report. Lows always alert, whatever you change.")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                } else if loaded {
                    VStack(spacing: 6) {
                        Image(systemName: "bell.slash.fill")
                            .scaledFont(size: 26)
                            .foregroundStyle(GlucoseRange.inRange.color)
                        Text("No alerts in the last 7 days.")
                            .scaledFont(size: 12, weight: .semibold)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            }
            .padding(.horizontal, 2)
        }
        .pageTitle(L("Alert review"), icon: "bell.badge.fill", color: .red, back: true)
        .task {
            let high = store.snapshot?.targetHigh ?? 180, unit = store.unit, events = store.events
            review = await Task.detached {
                AlertReview(records: AlertLog.load(), readings: HistoryStore.load(), high: high, unit: unit,
                            quietHours: UserSettings.quietHoursEnabled, events: events)
            }.value
            loaded = true
            // Heart rate around this week's lows (likely pressure lows left out).
            let low = store.snapshot?.targetLow ?? 70, now = Date.now
            let since = now.addingTimeInterval(-7 * 86_400)
            let samples = await HealthSync.heartRates(from: since.addingTimeInterval(-3600), to: now)
            guard !samples.isEmpty else { return }
            heart = await Task.detached {
                let readings = HistoryStore.load().filter { $0.date >= since }
                let pressure = PressureLow.episodes(readings, low: low, events: events)
                let lows = GlucoseStats.lowEpisodes(PressureLow.removing(pressure, from: readings), low: low)
                return LowHeartRate.finding(lows: lows, samples: samples, events: events)
            }.value
        }
    }

    // MARK: Cards

    private func header(_ title: String, icon: String, color: Color, trailing: String? = nil) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color)
            Text(title)
                .scaledFont(size: 13, weight: .bold, design: .rounded)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// Total, a per-day figure, and seven stacked day bars.
    private func overview(_ r: AlertReview) -> some View {
        let perDay = Double(r.total) / Double(r.days)
        let snoozed = r.counts.reduce(0) { $0 + $1.snoozed }
        let peak = max(r.daily.map { $0.lows + $0.others }.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 6) {
            header(L("Last 7 days"), icon: "bell.badge.fill", color: .red,
                   trailing: snoozed > 0 ? L("\(snoozed) snoozed") : nil)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(r.total)")
                        .scaledFont(size: 30, weight: .heavy, design: .rounded)
                        .foregroundStyle(Color.red.gradient)
                    Text(LF("%.1f a day", perDay))
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                    if r.pressureAlerts > 0 {
                        Label("\(r.pressureAlerts) more in pressure lows", systemImage: "bed.double.fill")
                            .scaledFont(size: 8)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(r.daily.enumerated()), id: \.offset) { i, day in
                        VStack(spacing: 2) {
                            VStack(spacing: 1) {
                                Capsule().fill(Self.highColor)
                                    .frame(height: barHeight(day.others, peak: peak))
                                Capsule().fill(Self.lowColor)
                                    .frame(height: barHeight(day.lows, peak: peak))
                            }
                            .frame(width: 8, height: 34, alignment: .bottom)
                            .background(alignment: .bottom) {
                                Capsule().fill(.white.opacity(0.08)).frame(width: 8, height: 34)
                            }
                            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                                .scaledFont(size: 8, weight: i == r.daily.count - 1 ? .bold : .medium)
                                .foregroundStyle(i == r.daily.count - 1 ? .primary : .secondary)
                        }
                    }
                }
                .accessibilityHidden(true)
            }
            .monospacedDigit()
        }
        .padding(10)
        .cardSurface()
    }

    private func barHeight(_ n: Int, peak: Int) -> CGFloat {
        n == 0 ? 0 : max(3, 34 * CGFloat(n) / CGFloat(peak))
    }

    /// Each alert kind with a bar: solid for answered, faded for snoozed.
    private func breakdown(_ r: AlertReview) -> some View {
        let most = max(r.counts.first?.sent ?? 1, 1)
        return VStack(alignment: .leading, spacing: 7) {
            header(L("What fired"), icon: "list.bullet", color: .secondary)
            ForEach(r.counts, id: \.alert) { count in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: count.alert.symbol)
                            .scaledFont(size: 11)
                            .foregroundStyle(count.alert.color)
                            .frame(width: 14)
                        Text(count.alert.listName)
                            .scaledFont(size: 12, weight: .semibold)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(count.sent)")
                            .scaledFont(size: 14, weight: .bold, design: .rounded)
                    }
                    GeometryReader { geo in
                        let full = geo.size.width * CGFloat(count.sent) / CGFloat(most)
                        let snoozedWidth = full * CGFloat(count.snoozed) / CGFloat(max(count.sent, 1))
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.08))
                            Capsule().fill(count.alert.color.opacity(0.35)).frame(width: full)
                            Capsule().fill(count.alert.color).frame(width: max(full - snoozedWidth, 0))
                        }
                    }
                    .frame(height: 5)
                    .padding(.leading, 19)
                    if count.snoozed > 0 {
                        Text("\(count.snoozed) snoozed")
                            .scaledFont(size: 9, weight: .medium)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 19)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
        .padding(10)
        .cardSurface()
    }

    /// When alerts came, by 3-hour block, and how often Low soon was right.
    @ViewBuilder
    private func timing(_ r: AlertReview) -> some View {
        let peak = max(r.blocks.max() ?? 1, 1)
        let top = r.blocks.firstIndex(of: r.blocks.max() ?? 0) ?? 0
        VStack(alignment: .leading, spacing: 6) {
            header(L("When"), icon: "clock.fill", color: .orange,
                   trailing: r.busiest.map { L("Busiest \($0.start):00–\(($0.start + 3) % 24):00") })
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<r.blocks.count, id: \.self) { i in
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(i == top ? Color.orange : .white.opacity(r.blocks[i] == 0 ? 0.12 : 0.35))
                            .frame(width: 10, height: r.blocks[i] == 0 ? 3 : max(5, 28 * CGFloat(r.blocks[i]) / CGFloat(peak)))
                            .frame(height: 28, alignment: .bottom)
                        Text(i % 2 == 0 ? "\(i * 3)" : " ")
                            .scaledFont(size: 8, weight: .medium)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            if r.predictedLows > 0 {
                Divider().opacity(0.4)
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.12), lineWidth: 4)
                        Circle()
                            .trim(from: 0, to: CGFloat(r.predictedLowsReached) / CGFloat(r.predictedLows))
                            .stroke(Self.lowColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "clock.fill")
                            .scaledFont(size: 9)
                            .foregroundStyle(Self.lowColor)
                    }
                    .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Low soon")
                            .scaledFont(size: 12, weight: .semibold)
                        Text("\(r.predictedLowsReached) of \(r.predictedLows) went on to reach low")
                            .scaledFont(size: 10)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
        .padding(10)
        .cardSurface()
    }

    private func heartCard(_ f: LowHeartRate.Finding) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(L("Heart rate in lows"), icon: "heart.fill", color: .pink,
                   trailing: L("\(f.rose) of \(f.lows)"))
            HStack(spacing: 3) {
                ForEach(0..<f.lows, id: \.self) { i in
                    Image(systemName: i < f.rose ? "heart.fill" : "heart")
                        .scaledFont(size: 11)
                        .foregroundStyle(i < f.rose ? Color.pink : Color.secondary)
                }
            }
            .accessibilityHidden(true)
            Text(LowHeartRate.note(f))
                .scaledFont(size: 11)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    @ViewBuilder
    private func tips(_ r: AlertReview) -> some View {
        if r.suggestions.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(GlucoseRange.inRange.color)
                Text("Nothing looks like noise this week.")
                    .scaledFont(size: 12, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                header(L("Try this"), icon: "lightbulb.fill", color: .yellow,
                       trailing: r.suggestions.count > 1 ? L("\(r.suggestions.count) ideas") : nil)
                ForEach(Array(r.suggestions.enumerated()), id: \.offset) { i, tip in
                    if i > 0 { Divider().opacity(0.4) }
                    Text(tip)
                        .scaledFont(size: 12)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .cardSurface()
        }
    }
}
