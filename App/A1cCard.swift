import SwiftUI
import WidgetKit

/// Estimated HbA1c from the last 90 days, with a bar for each month. Adjusted
/// to the last lab result when there is one; the next lab's forecast and the
/// goal show underneath. Opens the A1c page.
struct A1cCard: View {
    /// 90 days of 15-minute slots and what they add up to; nil while loading
    /// (worked out once by the Stats page, off the main thread).
    let slots: [GlucoseReading]?
    let summary: A1cSummary?

    var body: some View {
        if let slots, let summary {
            NavigationLink(destination: A1cView(slots: slots)) { card(summary) }
                .buttonStyle(.plain)
                .accessibilityHint("Opens lab results, forecast and goal")
        }
    }

    private func card(_ s: A1cSummary) -> some View {
        let e = s.estimate
        let tint = A1cStyle.color(s.percent)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "drop.circle.fill").foregroundStyle(tint)
                Text("Estimated A1c")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Text(s.calibration != nil ? "Lab-matched" : "90 days")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(format: "%.1f%%", s.percent))
                        .scaledFont(size: 30, weight: .heavy, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(tint.gradient)
                        .opacity(e.confidence == .early ? 0.7 : 1)
                    Text("\(Int(s.mmolPerMol.rounded())) mmol/mol")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                MonthBars(months: e.months.map { $0.map { $0 + s.offset } })
                    .frame(width: 66, height: 48)
            }
            if let change = e.monthChange, abs(change) >= 0.1 {
                Label(String(format: "%@%.1f vs the month before", change > 0 ? "+" : "−", abs(change)),
                      systemImage: change > 0 ? "arrow.up.right" : "arrow.down.right")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(change > 0 ? GlucoseRange.high.color : GlucoseRange.inRange.color)
            }
            if let forecast = s.forecast, let next = s.nextLab {
                Label(String(format: "Lab %@: ~%.1f%%", next.formatted(.dateTime.month(.abbreviated).day()), forecast),
                      systemImage: "calendar")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(A1cStyle.color(forecast))
            }
            if let goal = s.goal, let onTrack = s.onTrack {
                Label(String(format: "Goal %.1f%%: %@", goal, onTrack ? "on track" : "not yet"),
                      systemImage: onTrack ? "checkmark.circle.fill" : "target")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(onTrack ? GlucoseRange.inRange.color : .orange)
            }
            Text("\(e.note) An estimate, not a lab test.")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(A1cStyle.spoken(s))
    }
}

enum A1cStyle {
    /// Green under 7%, amber to 8%, then the high colour.
    static func color(_ percent: Double) -> Color {
        switch percent {
        case ..<7: return GlucoseRange.inRange.color
        case ..<8: return .orange
        default: return GlucoseRange.high.color
        }
    }

    static func spoken(_ s: A1cSummary) -> String {
        var text = String(format: "Estimated A1c %.1f percent over 90 days", s.percent)
        if s.calibration != nil { text += ", matched to your lab" }
        text += ". "
        if let f = s.forecast, let next = s.nextLab {
            text += String(format: "About %.1f percent expected on %@. ", f, next.formatted(date: .abbreviated, time: .omitted))
        }
        if let goal = s.goal, let onTrack = s.onTrack {
            text += String(format: "Goal %.1f percent, %@. ", goal, onTrack ? "on track" : "not on track yet")
        }
        return text + s.estimate.note
    }
}

/// Where the A1c numbers come from: the stores, or demo data in debug builds
/// (A1C_DEMO=1: three months coming down, a lab, a next lab date and a goal).
enum A1cSource {
    static func slots(_ loaded: [GlucoseReading]?) -> [GlucoseReading]? {
        #if DEBUG
        if demo { return demoSlots }
        #endif
        return loaded
    }

    /// Bumped when a lab, the next lab date or the goal changes, so cached numbers reload.
    static let revisionKey = "a1c.revision"

    /// A lab, the next lab date or the goal changed: reload the cached numbers,
    /// the complication and the result reminders.
    static func changed() {
        let defaults = AppGroup.defaults
        defaults.set(defaults.integer(forKey: revisionKey) + 1, forKey: revisionKey)
        WidgetCenter.shared.reloadTimelines(ofKind: A1cWidgetKind.kind)
        if #available(watchOS 26.0, *) { WidgetCenter.shared.invalidateRelevance(ofKind: A1cWidgetKind.moment) }
        Task { await A1cReminder.sync() }
    }

    static func summary(slots: [GlucoseReading], now: Date) -> A1cSummary? {
        A1cSummary(slots: slots, now: now, labs: labs(slots: slots), nextLab: nextLab, goal: goal)
    }

    static func labs(slots: [GlucoseReading]) -> [A1cLab] {
        #if DEBUG
        if demo {
            let date = Date.now.addingTimeInterval(-25 * 86_400)
            return [A1cLab(percent: 7.4, date: Date.now.addingTimeInterval(-200 * 86_400), offset: nil),
                    A1cLab(percent: 6.7, date: date, offset: A1cPlan.offset(lab: 6.7, date: date, slots: slots))]
        }
        #endif
        return A1cPlan.labs
    }

    static var nextLab: Date? {
        #if DEBUG
        if demo { return Calendar.current.startOfDay(for: .now.addingTimeInterval(38 * 86_400)) }
        #endif
        return A1cPlan.nextLab
    }

    static var goal: Double? {
        #if DEBUG
        // A1C_GOAL overrides it, to see a goal that isn't on track yet.
        if demo { return Double(ProcessInfo.processInfo.environment["A1C_GOAL"] ?? "") ?? 7.0 }
        #endif
        return A1cPlan.goal
    }

    static func days() -> [DailyLog.Day] {
        #if DEBUG
        if demo {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: .now)
            // The last 90 days from the demo slots, so the line ends at the headline;
            // before that, up over the summer and back: ~140 → ~175 → ~165 mg/dL.
            var days = Dictionary(grouping: demoSlots) { calendar.startOfDay(for: $0.date) }
                .map { DailyLog.Day(start: $0, mean: $1.map(\.mgdl).reduce(0, +) / Double($1.count), slots: $1.count) }
            let first = days.map(\.start).min() ?? today
            for back in 1...240 {
                let start = calendar.date(byAdding: .day, value: -back, to: first)!
                let mean = 158 + 18 * sin(Double(back) / 45) + 6 * sin(Double(back) * 1.7)
                days.append(DailyLog.Day(start: start, mean: mean, slots: back % 23 == 5 ? 30 : 92))
            }
            return days.sorted { $0.start < $1.start }
        }
        #endif
        return DailyLog.load()
    }

    #if DEBUG
    static var demo: Bool { ProcessInfo.processInfo.environment["A1C_DEMO"] == "1" }

    /// Made once: three months of slots take a moment.
    static let demoSlots: [GlucoseReading] = {
        let now = Date.now.timeIntervalSince1970
        // Coming down over three months: about 165 → 140 mg/dL.
        return stride(from: now - 90 * 86_400, to: now, by: 900).map { t in
            let h = t / 3600
            let drift = 25 * (now - t) / (90 * 86_400)
            // Nights improved most: 40 higher three months ago.
            let hour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t))
            let night = hour < 6 ? 40 * (now - t) / (90 * 86_400) : 0
            return GlucoseReading(mgdl: 140 + drift + night + 45 * sin(h / 1.7) + 12 * sin(h * 1.3), trend: .unknown,
                                  date: Date(timeIntervalSince1970: t))
        }
    }()
    #endif
}

/// Three bars, oldest month first (3m, 2m and 1m ago), scaled between 5.5% and 8.5% so a few tenths show.
struct MonthBars: View {
    let months: [Double?]

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(months.indices, id: \.self) { i in
                VStack(spacing: 2) {
                    GeometryReader { geo in
                        let value = months[i]
                        let fraction = value.map { min(1, max(0.08, ($0 - 5.5) / 3)) } ?? 0.08
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(value.map { A1cStyle.color($0).gradient } ?? Color.white.opacity(0.15).gradient)
                                .frame(height: geo.size.height * fraction)
                        }
                    }
                    Text("\(3 - i)m")
                        .scaledFont(size: 8, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}
