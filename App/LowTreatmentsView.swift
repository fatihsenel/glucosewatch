import SwiftUI

/// Each low treated in the last week, newest first: when, how much, and the
/// way back up on a small curve.
struct LowTreatmentsView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let low = store.snapshot?.targetLow ?? 70
        let list = LowHistory.treatments(events: store.events, readings: store.timeline, low: low)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if list.isEmpty {
                    Text("No lows treated in the last 7 days.")
                        .scaledFont(size: 13)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                ForEach(list) { treatment in
                    TreatmentRow(treatment: treatment, low: low, unit: store.unit)
                }
                if !list.isEmpty {
                    Text("Back in range is the first reading at or above your low limit after a low reading near treating.")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Lows treated")
    }
}

private struct TreatmentRow: View {
    let treatment: LowHistory.Treatment
    let low: Double
    let unit: GlucoseUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(when)
                    .scaledFont(size: 13, weight: .semibold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let grams = treatment.grams {
                    Text("\(Int(grams.rounded())) g")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                        .foregroundStyle(.orange)
                        .fixedSize()
                }
            }
            RecoveryCurve(treatment: treatment, low: low)
                .frame(height: 34)
            Text(detail)
                .scaledFont(size: 10)
                .foregroundStyle(treatment.recovery == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(GlucoseRange.inRange.color))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Low treated \(when)" + (treatment.grams.map { ", \(Int($0.rounded())) grams" } ?? ""))
        .accessibilityValue(detail)
    }

    /// "Today 14:05", "Yesterday 22:40", "Tue 09:12".
    private var when: String {
        let cal = Calendar.current
        let time = treatment.date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(treatment.date) { return "Today \(time)" }
        if cal.isDateInYesterday(treatment.date) { return "Yesterday \(time)" }
        return "\(treatment.date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    private var detail: String {
        var parts: [String] = []
        if let recovery = treatment.recovery {
            parts.append("Back in \(max(1, Int((recovery / 60).rounded()))) min")
        } else if treatment.curve.isEmpty {
            parts.append("No readings around it")
        } else {
            parts.append("Not timed")
        }
        if let lowest = treatment.lowest, lowest < low {
            parts.append("lowest \(unit.format(lowest))")
        }
        return parts.joined(separator: " · ")
    }
}

/// From 15 min before treating to 90 min after: the low limit dashed, the
/// treatment as a tick, readings below the limit in the low colour and the
/// first one back above it marked.
private struct RecoveryCurve: View {
    let treatment: LowHistory.Treatment
    let low: Double

    var body: some View {
        Canvas { context, size in
            let start = treatment.date.addingTimeInterval(-LowHistory.curveBefore)
            let span = LowHistory.curveBefore + LowHistory.curveAfter
            let values = treatment.curve.map(\.mgdl)
            let lo = min((values.min() ?? low) - 5, low - 15)
            let hi = max((values.max() ?? low) + 5, low + 40)
            func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / span) * size.width }
            func y(_ v: Double) -> CGFloat { size.height * (1 - CGFloat((v - lo) / (hi - lo))) }

            // Low limit.
            var limit = Path()
            limit.move(to: CGPoint(x: 0, y: y(low)))
            limit.addLine(to: CGPoint(x: size.width, y: y(low)))
            context.stroke(limit, with: .color(GlucoseRange.low.color.opacity(0.5)),
                           style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            // Treatment tick.
            var tick = Path()
            tick.move(to: CGPoint(x: x(treatment.date), y: 0))
            tick.addLine(to: CGPoint(x: x(treatment.date), y: size.height))
            context.stroke(tick, with: .color(.orange.opacity(0.8)), lineWidth: 1.5)

            guard !treatment.curve.isEmpty else { return }
            var line = Path()
            for (i, r) in treatment.curve.enumerated() {
                let p = CGPoint(x: x(r.date), y: y(r.mgdl))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            context.stroke(line, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            for r in treatment.curve where r.mgdl < low {
                let p = CGPoint(x: x(r.date), y: y(r.mgdl))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                             with: .color(GlucoseRange.low.color))
            }
            if let recovery = treatment.recovery,
               let back = treatment.curve.first(where: { $0.date == treatment.date.addingTimeInterval(recovery) }) {
                let p = CGPoint(x: x(back.date), y: y(back.mgdl))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)),
                             with: .color(GlucoseRange.inRange.color))
            }
        }
        .accessibilityHidden(true)
    }
}
