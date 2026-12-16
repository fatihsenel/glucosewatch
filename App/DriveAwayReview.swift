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
        .pageTitle("Drive check", icon: "car.fill", color: tint, back: true)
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
                .foregroundStyle(summary.lows > 0 ? GlucoseRange.low.color : summary.inRange >= 0.7 ? GlucoseRange.inRange.color : .orange)
            row("In range", "\(Int((summary.inRange * 100).rounded()))%")
            row("Average", "\(unit.format(summary.mean)) \(unit.label)")
            if let lowest = summary.lowest {
                row("Lowest", "\(unit.format(lowest.mgdl)) at \(lowest.date.formatted(date: .omitted, time: .shortened))",
                    color: GlucoseRange.low.color)
            }
            if let highest = summary.highest {
                row("Highest", "\(unit.format(highest.mgdl)) at \(highest.date.formatted(date: .omitted, time: .shortened))",
                    color: GlucoseRange.high.color)
            }
            if summary.treated > 0 {
                row("Treated", summary.treated == 1 ? "1 low" : "\(summary.treated) lows")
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
        return h == 1 ? "hour" : "\(h) hours"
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

/// The last 7 days of alerts: counts, what was snoozed, and suggestions.
struct AlertReviewView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var review: AlertReview?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let review {
                    Text("\(review.total) alert\(review.total == 1 ? "" : "s") in 7 days")
                        .scaledFont(size: 16, weight: .heavy, design: .rounded)
                    VStack(spacing: 4) {
                        ForEach(review.counts, id: \.alert) { count in
                            HStack {
                                Text(count.alert.listName).scaledFont(size: 12)
                                Spacer(minLength: 4)
                                if count.snoozed > 0 {
                                    Text("\(count.snoozed) snoozed").scaledFont(size: 10).foregroundStyle(.secondary)
                                }
                                Text("\(count.sent)").scaledFont(size: 14, weight: .bold, design: .rounded)
                            }
                            .monospacedDigit()
                        }
                    }
                    .padding(8)
                    .cardSurface()
                    if review.predictedLows > 0 {
                        Text("Low soon: \(review.predictedLowsReached) of \(review.predictedLows) went on to reach low.")
                            .scaledFont(size: 11)
                            .foregroundStyle(.secondary)
                    }
                    if let busiest = review.busiest {
                        Text("Busiest: \(busiest.start):00–\((busiest.start + 3) % 24):00, \(Int((busiest.share * 100).rounded()))% of non-low alerts.")
                            .scaledFont(size: 11)
                            .foregroundStyle(.secondary)
                    }
                    if review.suggestions.isEmpty {
                        Label("Nothing looks like noise this week.", systemImage: "checkmark.circle.fill")
                            .scaledFont(size: 12, weight: .semibold)
                            .foregroundStyle(GlucoseRange.inRange.color)
                    } else {
                        ForEach(review.suggestions, id: \.self) { tip in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                                Text(tip).fixedSize(horizontal: false, vertical: true)
                            }
                            .scaledFont(size: 12)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardSurface()
                        }
                    }
                    Text("A summary also arrives with the weekly report. Lows always alert, whatever you change.")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                } else if loaded {
                    Text("No alerts in the last 7 days.")
                        .scaledFont(size: 12)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .pageTitle("Alert review", icon: "bell.badge.fill", color: .red, back: true)
        .task {
            let high = store.snapshot?.targetHigh ?? 180, unit = store.unit
            review = await Task.detached {
                AlertReview(records: AlertLog.load(), readings: HistoryStore.load(), high: high, unit: unit,
                            quietHours: UserSettings.quietHoursEnabled)
            }.value
            loaded = true
        }
    }
}
