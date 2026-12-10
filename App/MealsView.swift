import SwiftUI
import Charts

/// "1h 05m" / "45m".
func durationText(minutes: Int) -> String {
    minutes >= 60 ? String(format: "%dh %02dm", minutes / 60, minutes % 60) : "\(minutes)m"
}

extension MealResponse {
    /// Green for a small rise, orange for a moderate one, red for a big spike.
    var riseColor: Color {
        switch rise {
        case ..<50: return GlucoseRange.inRange.color
        case ..<100: return .orange
        default: return GlucoseRange.high.color
        }
    }

    var statusNote: String? {
        switch status {
        case .complete: return nil
        case .inProgress: return "so far"
        case .cutShort: return "until next meal"
        }
    }
}

/// Every logged meal with enough data around it: how far glucose rose, when it
/// peaked and when it came back down.
struct MealResponseView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let responses = MealResponse.all(events: store.events, readings: store.timeline)
        let complete = responses.filter { $0.status == .complete }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if responses.isEmpty {
                    Text("Log meals to see how glucose responds. Needs readings from around the meal and up to 3 hours after.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    if complete.count >= 2 {
                        let avg = complete.map(\.rise).reduce(0, +) / Double(complete.count)
                        let backs = complete.compactMap(\.minutesBack)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AVERAGE RISE")
                                .scaledFont(size: 10, weight: .semibold)
                                .foregroundStyle(.secondary)
                            Text("+\(store.unit.format(avg))")
                                .scaledFont(size: 28, weight: .heavy, design: .rounded)
                                .foregroundStyle(.orange.gradient)
                            Text(backs.isEmpty
                                 ? "over \(complete.count) meals"
                                 : "over \(complete.count) meals · back in ~\(durationText(minutes: backs.reduce(0, +) / backs.count))")
                                .scaledFont(size: 11)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(responses) { response in
                        NavigationLink(destination: MealDetailView(response: response)) {
                            MealRow(response: response, unit: store.unit)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("Rise is from the reading at the meal to the highest in the next 3 hours. \"Back\" is when it returns within \(store.unit.format(MealResponse.backMargin)) of the start.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .pageTitle("Meals", icon: "fork.knife", color: .orange, back: true)
    }
}

private struct MealRow: View {
    let response: MealResponse
    let unit: GlucoseUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(response.meal.detail)
                    .scaledFont(size: 13, weight: .semibold)
                Spacer(minLength: 4)
                Text(response.meal.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Text("+\(unit.format(max(0, response.rise)))")
                    .scaledFont(size: 17, weight: .heavy, design: .rounded)
                    .foregroundStyle(response.riseColor)
                Text(summary)
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
    }

    private var summary: String {
        var parts = ["peak \(durationText(minutes: response.minutesToPeak))"]
        if let back = response.minutesBack { parts.append("back \(durationText(minutes: back))") }
        if let note = response.statusNote { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

/// One meal: the curve from 30 minutes before to 3 hours after.
struct MealDetailView: View {
    let response: MealResponse
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        let unit = store.unit
        let start = response.meal.date
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    RuleMark(y: .value("Start", unit.convert(response.baseline)))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(.white.opacity(0.4))
                    RuleMark(x: .value("Meal", 0))
                        .foregroundStyle(.orange.opacity(0.7))
                    ForEach(response.points, id: \.date) { r in
                        LineMark(x: .value("Min", r.date.timeIntervalSince(start) / 60),
                                 y: .value("Glucose", unit.convert(r.mgdl)))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .foregroundStyle(response.riseColor)
                    }
                    PointMark(x: .value("Min", Double(response.minutesToPeak)),
                              y: .value("Peak", unit.convert(response.peak)))
                        .symbolSize(40)
                        .foregroundStyle(.white)
                }
                .chartXScale(domain: -30...180)
                .chartYScale(domain: yDomain(unit))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Glucose after the meal")
                .accessibilityValue("From \(unit.format(response.baseline)) to a peak of \(unit.format(response.peak)) \(unit.label) after \(response.minutesToPeak) minutes")
                .chartXAxis {
                    AxisMarks(values: [0, 60, 120, 180]) { value in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel {
                            if let m = value.as(Int.self) { Text(m == 0 ? "0" : "\(m / 60)h") }
                        }
                        .font(.system(size: 9))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(.white.opacity(0.08))
                        AxisValueLabel().font(.system(size: 9))
                    }
                }
                .frame(height: 110)

                row("Start", unit.format(response.baseline))
                row("Peak", "\(unit.format(response.peak)) after \(durationText(minutes: response.minutesToPeak))")
                row("Rise", "+\(unit.format(max(0, response.rise)))", color: response.riseColor)
                row("Back", response.minutesBack.map { durationText(minutes: $0) } ?? (response.rise <= MealResponse.backMargin ? "barely rose" : "not yet"))
                if let insulin = response.insulin {
                    row("Insulin", insulin.rounded() == insulin ? "\(Int(insulin)) U" : String(format: "%.1f U", insulin))
                }
                if let note = response.statusNote {
                    Text("Measured \(note).")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .pageTitle(response.meal.detail, icon: "fork.knife", color: .orange, back: true)
    }

    private func yDomain(_ unit: GlucoseUnit) -> ClosedRange<Double> {
        let values = response.points.map(\.mgdl) + [response.baseline, response.peak]
        let pad = 15.0
        return unit.convert((values.min() ?? 70) - pad)...unit.convert((values.max() ?? 180) + pad)
    }

    private func row(_ title: String, _ value: String, color: Color = .white) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).foregroundStyle(color)
        }
        .scaledFont(size: 13)
    }
}
