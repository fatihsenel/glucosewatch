import SwiftUI
import Charts

/// Recurring patterns from the last 14 days, on the Stats page.
struct PatternsCard: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        if let snapshot = store.snapshot {
            let slots = HistoryStore.slots(days: Patterns.days, recent: store.timeline)
            let days = Set(slots.map { Calendar.current.startOfDay(for: $0.date) }).count
            let findings = Patterns.find(readings: slots, events: store.events,
                                         low: snapshot.targetLow, high: snapshot.targetHigh, unit: store.unit)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkle.magnifyingglass").foregroundStyle(.teal)
                    Text("Patterns")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                    Spacer(minLength: 0)
                    Text(min(days, Patterns.days) == 1 ? "1 day" : "\(min(days, Patterns.days)) days")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                }
                if days < Patterns.minimumDays {
                    Text("Patterns need \(Patterns.minimumDays) days of readings; \(days == 1 ? "there is 1" : "there are \(days)") so far.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                } else if findings.isEmpty {
                    Text("No recurring lows or highs stand out. Nice and even.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(findings) { f in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: f.symbol)
                                .scaledFont(size: 11, weight: .semibold)
                                .foregroundStyle(f.concern ? GlucoseRange.high.color : GlucoseRange.inRange.color)
                                .frame(width: 14)
                            Text(f.text)
                                .scaledFont(size: 11)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
            .accessibilityElement(children: .combine)
        }
    }
}

/// How glucose responds to each kind of exercise.
struct ExerciseInsightView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        ScrollView {
            if let snapshot = store.snapshot {
                let summaries = ExerciseInsight.summaries(events: store.events,
                                                          readings: HistoryStore.slots(days: HistoryStore.archiveDays, recent: store.timeline),
                                                          low: snapshot.targetLow)
                VStack(alignment: .leading, spacing: 8) {
                    if summaries.isEmpty {
                        Text(store.healthWorkouts
                             ? "Needs at least two sessions of the same kind of exercise with readings during them. Workouts from Health are added automatically."
                             : "Needs at least two sessions of the same kind of exercise with readings during them. Log exercise, or turn on Import workouts in Settings → Apple Health.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summaries) { s in
                        ExerciseSummaryCard(summary: s, unit: store.unit, low: snapshot.targetLow)
                    }
                    if !summaries.isEmpty {
                        Text("Change from the start to the end of each session, scaled to 30 minutes. \"Low after\" counts sessions followed by a low within 2 h. Up to 90 days of readings.")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .pageTitle("Exercise", icon: "figure.run", color: .mint, back: true)
        .pageBackground(Color.mint.opacity(0.5), for: .navigation)
    }
}

private struct ExerciseSummaryCard: View {
    let summary: ExerciseSummary
    let unit: GlucoseUnit
    let low: Double

    var body: some View {
        let change = summary.averageChangePer30
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(summary.name)
                    .scaledFont(size: 14, weight: .bold, design: .rounded)
                Spacer()
                Text("\(summary.sessions.count) sessions")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: change < 0 ? "arrow.down" : "arrow.up")
                    .scaledFont(size: 13, weight: .black)
                Text(unit.format(abs(change)))
                    .scaledFont(size: 22, weight: .heavy, design: .rounded)
                Text("\(unit.label) / 30 min")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(change <= -30 ? GlucoseRange.low.color : change < 0 ? .mint : GlucoseRange.high.color)

            // One bar per session, newest on the right.
            Chart(Array(summary.sessions.reversed().enumerated()), id: \.offset) { i, session in
                BarMark(x: .value("Session", i), y: .value("Change", unit.convert(session.changePer30)), width: .ratio(0.6))
                    .foregroundStyle(session.lowAfter ? GlucoseRange.low.color : .mint)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 28)
            .accessibilityHidden(true) // Summarised in the text around it.

            Text(summary.lowsAfter == 0
                 ? "No lows within 2 h after."
                 : "Low after \(summary.lowsAfter) of \(summary.sessions.count) sessions.")
                .scaledFont(size: 10)
                .foregroundStyle(summary.lowsAfter == 0 ? Color.secondary : GlucoseRange.low.color)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }
}
