import SwiftUI

/// Each low treated in the last week, newest first: when, how much, and the
/// way back up on a small curve.
struct LowTreatmentsView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let low = store.snapshot?.targetLow ?? 70
        let high = store.snapshot?.targetHigh ?? 180
        let list = LowHistory.treatments(events: store.events, readings: store.timeline, low: low)
        let follow = LowHistory.followThrough(list, high: high)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if list.isEmpty {
                    Text("No lows treated in the last 7 days.")
                        .scaledFont(size: 13)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }
                if let follow, let text = follow.text(high: high, unit: store.unit) {
                    FollowThroughCard(follow: follow, text: text)
                }
                ForEach(list) { treatment in
                    TreatmentRow(treatment: treatment, low: low, high: high, unit: store.unit)
                }
                if !list.isEmpty {
                    Text("Back in range is the first reading at or above your low limit after a low reading near treating. Afterwards looks 3 h ahead for a high.")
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
    let high: Double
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
            if let peak = treatment.peak, peak > high {
                Label("Then up to \(unit.format(peak)) within 3 h", systemImage: "arrow.up.right")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(GlucoseRange.high.color)
            }
        }
        .padding(8)
        .cardSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Low treated \(when)") + (treatment.grams.map { L(", \(Int($0.rounded())) grams") } ?? ""))
        .accessibilityValue(detail + (treatment.peak.map { $0 > high ? L(", then up to \(unit.format($0))") : "" } ?? ""))
    }

    /// "Today 14:05", "Yesterday 22:40", "Tue 09:12".
    private var when: String {
        let cal = Calendar.current
        let time = treatment.date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(treatment.date) { return L("Today \(time)") }
        if cal.isDateInYesterday(treatment.date) { return L("Yesterday \(time)") }
        return "\(treatment.date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    private var detail: String {
        var parts: [String] = []
        if let recovery = treatment.recovery {
            parts.append(L("Back in \(max(1, Int((recovery / 60).rounded()))) min"))
        } else if treatment.curve.isEmpty {
            parts.append(L("No readings around it"))
        } else {
            parts.append(L("Not timed"))
        }
        if let lowest = treatment.lowest, lowest < low {
            parts.append(L("lowest \(unit.format(lowest))"))
        }
        return parts.joined(separator: " · ")
    }
}

/// How treating usually goes, above the list.
struct FollowThroughCard: View {
    let follow: LowHistory.FollowThrough
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.up.circle.fill").foregroundStyle(.orange)
                Text("After treating")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(follow.count) this week")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if let grams = follow.typicalGrams {
                    stat("\(Int(grams.rounded())) g", L("usual"), .orange)
                }
                if let recovery = follow.typicalRecovery {
                    stat(L("\(max(1, Int((recovery / 60).rounded())))m"), L("back in range"), GlucoseRange.inRange.color)
                }
                if follow.withPeak > 0 {
                    stat("\(follow.rebounds)/\(follow.withPeak)", L("went high"),
                         follow.rebounds > 0 ? GlucoseRange.high.color : GlucoseRange.inRange.color)
                }
            }
            Text(text)
                .scaledFont(size: 11)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .cardSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("After treating")
        .accessibilityValue(text)
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .scaledFont(size: 16, weight: .heavy, design: .rounded)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .scaledFont(size: 8, weight: .medium)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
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
