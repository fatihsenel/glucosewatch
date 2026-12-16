import SwiftUI
import Charts

/// Last night at a glance: time in range, lowest value, lows and a small chart.
struct NightCard: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        if let snapshot = store.snapshot,
           let night = NightSummary.lastNight() {
            let report = NightSummary.report(store.timeline, night: night,
                                             low: snapshot.targetLow, high: snapshot.targetHigh)
            content(report, night: night, low: snapshot.targetLow, high: snapshot.targetHigh)
        }
    }

    @ViewBuilder
    private func content(_ report: NightReport?, night: DateInterval, low: Double, high: Double) -> some View {
        let unit = store.unit
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: "moon.stars.fill").foregroundStyle(.indigo)
                Text(NightSummary.isSleep(night) ? "Your sleep" : "Last night")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text("\(time(night.start))–\(time(night.end))")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }

            if let report {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int((report.inRange * 100).rounded()))%")
                        .scaledFont(size: 22, weight: .heavy, design: .rounded)
                        .foregroundStyle(GlucoseRange.inRange.color.gradient)
                        .lineLimit(1)
                        .fixedSize()
                    // Dropped when large text leaves no room; the % says enough.
                    ViewThatFits(in: .horizontal) {
                        Text("in range").lineLimit(1)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(report.stability.rawValue.capitalized)
                        .scaledFont(size: 10, weight: .bold)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(stabilityColor(report.stability).opacity(0.25)))
                        .foregroundStyle(stabilityColor(report.stability))
                }

                let domain = yDomain(report, low: low, high: high)
                Chart {
                    // Kept inside the chart's range: on a steady night the target band
                    // reaches far above the line and would draw over the row above.
                    RectangleMark(xStart: .value("Start", night.start), xEnd: .value("End", night.end),
                                  yStart: .value("Low", max(low, domain.lowerBound)),
                                  yEnd: .value("High", min(high, domain.upperBound)))
                        .foregroundStyle(GlucoseRange.inRange.color.opacity(0.12))
                    ForEach(report.slots, id: \.date) { r in
                        LineMark(x: .value("Time", r.date), y: .value("Glucose", r.mgdl))
                            .foregroundStyle(.white.opacity(0.85))
                            .interpolationMethod(.monotone)
                    }
                    // Each low flagged where it bottomed out.
                    ForEach(lowFlags(report, low: low), id: \.date) { r in
                        RuleMark(x: .value("Low", r.date), yStart: .value("Floor", domain.lowerBound),
                                 yEnd: .value("Glucose", r.mgdl))
                            .foregroundStyle(GlucoseRange.low.color.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Low", r.date), y: .value("Glucose", r.mgdl))
                            .symbol(.triangle)
                            .symbolSize(28)
                            .foregroundStyle(GlucoseRange.low.color)
                    }
                    PointMark(x: .value("Time", report.lowest.date), y: .value("Glucose", report.lowest.mgdl))
                        .foregroundStyle(GlucoseRange(report.lowest.mgdl, low: low, high: high).color)
                        .symbolSize(30)
                    // Likely pressure lows: marked, but not counted.
                    ForEach(report.pressureLows, id: \.start) { p in
                        RuleMark(x: .value("Pressure", p.start))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    }
                }
                .chartPlotStyle { plot in
                    // From the dark of the night to the first light of morning.
                    plot.background(
                        LinearGradient(stops: [.init(color: Color(red: 0.10, green: 0.10, blue: 0.32), location: 0),
                                               .init(color: Color(red: 0.16, green: 0.10, blue: 0.36), location: 0.55),
                                               .init(color: Color(red: 0.55, green: 0.25, blue: 0.40), location: 0.85),
                                               .init(color: Color(red: 0.95, green: 0.55, blue: 0.25), location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                            .opacity(0.55))
                }
                .chartXScale(domain: night.start...night.end)
                .chartYScale(domain: domain)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .topLeading) {
                    Image(systemName: "moon.fill")
                        .scaledFont(size: 7)
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(3)
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "sun.max.fill")
                        .scaledFont(size: 7)
                        .foregroundStyle(.yellow.opacity(0.9))
                        .padding(3)
                }
                .accessibilityHidden(true) // The numbers below say the same.

                HStack(spacing: 6) {
                    metric("AVG", unit.format(report.average))
                    metric("LOWEST", unit.format(report.lowest.mgdl),
                           tint: GlucoseRange(report.lowest.mgdl, low: low, high: high).color)
                    metric("LOWS", "\(report.lowEpisodes.count)",
                           tint: report.lowEpisodes.isEmpty ? GlucoseRange.inRange.color : GlucoseRange.low.color)
                }
                Text(caption(report, unit: unit, time: time))
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                if !report.pressureLows.isEmpty {
                    Label(PressureLow.note(report.pressureLows, unit: unit), systemImage: "bed.double.fill")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Not enough readings from last night. The watch needs readings for at least half the night.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .combine)
    }

    /// The bottom of each low: the lowest 15-minute slot within an hour of its start.
    private func lowFlags(_ r: NightReport, low: Double) -> [GlucoseReading] {
        r.lowEpisodes.compactMap { start in
            r.slots.filter { $0.date >= start.addingTimeInterval(-15 * 60) && $0.date <= start.addingTimeInterval(3600) }
                .min { $0.mgdl < $1.mgdl }
        }
        .filter { $0.mgdl < low + 5 && $0.date != r.lowest.date }
    }

    private func metric(_ title: String, _ value: String, tint: Color = .white) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .scaledFont(size: 14, weight: .bold, design: .rounded)
                .foregroundStyle(tint)
            Text(title)
                .scaledFont(size: 7, weight: .semibold)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func caption(_ r: NightReport, unit: GlucoseUnit, time: (Date) -> String) -> String {
        var parts = ["Lowest at \(time(r.lowest.date))", "highest \(unit.format(r.highest.mgdl))"]
        if r.highHours >= 0.5 { parts.append(String(format: "%.1f h high", r.highHours)) }
        if r.coverage < 0.9 { parts.append("\(Int((r.coverage * 100).rounded()))% of night covered") }
        return parts.joined(separator: " · ")
    }

    private func yDomain(_ r: NightReport, low: Double, high: Double) -> ClosedRange<Double> {
        let values = r.slots.map(\.mgdl) + [r.lowest.mgdl, low]
        let lower = (values.min() ?? low) - 10
        let upper = max(values.max() ?? high, r.highest.mgdl) + 10
        return lower...upper
    }

    private func stabilityColor(_ s: NightReport.Stability) -> Color {
        switch s {
        case .steady: return GlucoseRange.inRange.color
        case .moderate: return .yellow
        case .variable: return GlucoseRange.high.color
        }
    }
}
