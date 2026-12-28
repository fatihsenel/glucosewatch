import SwiftUI
import Charts
import WidgetKit

/// The A1c page: the estimate, matched to lab results; what the next lab will
/// likely show; what average reaches the goal; and the estimate over the year.
struct A1cView: View {
    @EnvironmentObject private var store: GlucoseStore
    let slots: [GlucoseReading]
    @AppStorage(A1cSource.revisionKey, store: AppGroup.defaults) private var revision = 0
    /// Worked out off the main thread, again whenever something changes.
    @State private var summary: A1cSummary?
    @State private var labs: [A1cLab] = []
    @State private var points: [(date: Date, percent: Double)] = []
    @State private var drivers: A1cDrivers?
    @State private var rangeForGoal: RangeForGoal?
    @State private var loaded = false
    @State private var sheet: Sheet?
    @State private var deleting: A1cLab?

    enum Sheet: String, Identifiable {
        case lab, nextLab, goal
        var id: String { rawValue }
    }

    var body: some View {
        let now = store.snapshot?.current.date ?? .now
        ScrollView {
            if let s = summary {
                VStack(alignment: .leading, spacing: 10) {
                    header(s)
                    if let drivers { driversCard(drivers) }
                    forecast(s, now: now)
                    goal(s)
                    YearChart(points: points, labs: labs, goal: s.goal)
                    labList(labs)
                    Text("The estimate is GMI (3.31 + 0.02392 × average mg/dL) over 90 days, with recent weeks weighted most, the way red cells carry glucose. A lab result corrects it for how your own blood glycates. Not a medical device.")
                        .scaledFont(size: 9)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            } else if loaded {
                Text("Needs at least 3 days of readings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: revision) {
            let slots = slots
            let low = store.snapshot?.targetLow ?? 70, high = store.snapshot?.targetHigh ?? 180
            let result = await Task.detached {
                () -> (A1cSummary?, [A1cLab], [(date: Date, percent: Double)], A1cDrivers?, RangeForGoal?) in
                let summary = A1cSource.summary(slots: slots, now: now)
                let points = DailyLog.trail(A1cSource.days(), now: now, offset: summary?.offset ?? 0)
                let drivers = A1cDrivers(slots: slots, now: now, low: low, high: high)
                let range = summary?.neededMean.flatMap {
                    RangeForGoal(slots: slots, now: now, neededMean: $0, low: low, high: high)
                }
                return (summary, A1cSource.labs(slots: slots), points, drivers, range)
            }.value
            (summary, labs, points, drivers, rangeForGoal) = result
            loaded = true
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .lab: LabEntryView(slots: slots, suggested: summary?.percent) { changed() }
            case .nextLab: NextLabView { changed() }
            case .goal: GoalView { changed() }
            }
        }
        .confirmationDialog("Delete this lab result?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { lab in
            Button("Delete", role: .destructive) {
                A1cPlan.removeLab(lab)
                changed()
            }
        }
        .pageTitle(L("A1c"), icon: "drop.circle.fill", color: GlucoseRange.inRange.color, back: true)
        .pageBackground(GlucoseRange.inRange.color.opacity(0.5), for: .navigation)
    }

    private func changed() { A1cSource.changed() }

    private func header(_ s: A1cSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "%.1f%%", locale: .current, s.percent))
                .scaledFont(size: 38, weight: .heavy, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(A1cStyle.color(s.percent).gradient)
            Text("\(Int(s.mmolPerMol.rounded())) mmol/mol · \(Int(s.estimate.daysOfData.rounded())) days of data")
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(.secondary)
            if let lab = s.calibration, let offset = lab.offset {
                Text(LF("GMI %.1f%%, %@%.1f to match your %@ lab", s.estimate.percent,
                            offset >= 0 ? "+" : "−", abs(offset), lab.date.formatted(.dateTime.month(.abbreviated).day())))
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
            } else {
                Text("Plain GMI. Add a lab result to match it to your blood.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func forecast(_ s: A1cSummary, now: Date) -> some View {
        Button { sheet = .nextLab } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label("Next lab", systemImage: "calendar")
                    .scaledFont(size: 12, weight: .bold)
                if let next = s.nextLab {
                    let weeks = Int((next.timeIntervalSince(now) / (7 * 86_400)).rounded())
                    Text("\(next.formatted(.dateTime.month(.abbreviated).day())) · \(weeks < 2 ? L("in \(max(1, Int((next.timeIntervalSince(now) / 86_400).rounded(.up)))) days") : L("in \(weeks) weeks"))")
                        .scaledFont(size: 11)
                        .foregroundStyle(.secondary)
                    if let f = s.forecast, let recent = s.recentMean {
                        Text(String(format: "~%.1f%%", f))
                            .scaledFont(size: 24, weight: .heavy, design: .rounded)
                            .foregroundStyle(A1cStyle.color(f))
                        Text("Likely, if the weeks until then average \(store.unit.format(recent)) \(store.unit.label) like the last 2.")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Needs 3 days in the last 2 weeks to forecast.")
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Set the date of your next blood test to see what it will likely show.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Sets the next lab date")
    }

    private func goal(_ s: A1cSummary) -> some View {
        Button { sheet = .goal } label: {
            VStack(alignment: .leading, spacing: 3) {
                if let goal = s.goal, let needed = s.neededMean {
                    Label(LF("Goal %.1f%%", goal), systemImage: "target")
                        .scaledFont(size: 12, weight: .bold)
                    if needed < RangeBand.veryLowLimit + 16 {
                        Text(s.nextLab != nil ? "Out of reach by the next lab. Aim for the one after." : "Out of reach. Aim for the one after.")
                            .scaledFont(size: 11)
                            .foregroundStyle(.orange)
                    } else {
                        Text(s.nextLab != nil ? "Keep your average under \(store.unit.format(needed)) \(store.unit.label) until the lab." : "Keep your average under \(store.unit.format(needed)) \(store.unit.label).")
                            .scaledFont(size: 11)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let recent = s.recentMean, let onTrack = s.onTrack {
                        Label("Last 2 weeks: \(store.unit.format(recent))", systemImage: onTrack ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(onTrack ? GlucoseRange.inRange.color : .orange)
                    }
                    if let r = rangeForGoal {
                        rangeLine(r)
                    }
                } else {
                    Label("Set a goal", systemImage: "target")
                        .scaledFont(size: 12, weight: .bold)
                    Text("See the average that gets you there.")
                        .scaledFont(size: 10)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Changes the A1c goal")
    }

    /// Time in range now and what the goal needs, as hours a day.
    private func rangeLine(_ r: RangeForGoal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "clock.fill").foregroundStyle(GlucoseRange.inRange.color)
                Text(LF("In range %.1f h a day", r.hoursNow))
            }
            .scaledFont(size: 10, weight: .semibold)
            if r.extraHours >= 0.1 {
                Text(r.reachable
                     ? LF("About %.1f h more, with highs brought down to %@, gets there: %.0f h a day in range.",
                              r.extraHours, store.unit.format(store.snapshot?.targetHigh ?? 180), r.hoursNeeded.rounded())
                     : L("Bringing every high into range isn't enough on its own; the in-range average needs to come down too."))
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 2)
    }

    /// Last month against the one before, by part of the day.
    private func driversCard(_ d: A1cDrivers) -> some View {
        let biggest = max(0.05, d.parts.map { abs($0.effect) }.max() ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            Label("What moved it", systemImage: "arrow.left.arrow.right")
                .scaledFont(size: 12, weight: .bold)
            Text(LF("%@%.1f vs the month before. %@", d.change >= 0 ? "+" : "−", abs(d.change), d.headline(unit: store.unit)))
                .scaledFont(size: 10)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(A1cDrivers.partNames.map(\.1), id: \.self) { name in
                if let part = d.parts.first(where: { $0.name == name }) {
                    HStack(spacing: 4) {
                        Text(name)
                            .scaledFont(size: 10)
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        DriverBar(fraction: part.effect / biggest)
                            .frame(height: 8)
                        Text(String(format: "%@%.2f", locale: .current, part.effect >= 0 ? "+" : "−", abs(part.effect)))
                            .scaledFont(size: 10, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(LF("%@: %@ %.2f points, average %@ from %@", name,
                                               part.effect >= 0 ? L("up") : L("down"), abs(part.effect),
                                               store.unit.format(part.mean), store.unit.format(part.previousMean)))
                }
            }
            if abs(d.above - d.previousAbove) >= 0.02 {
                Text("Time high: \(Int((d.previousAbove * 100).rounded()))% → \(Int((d.above * 100).rounded()))%")
                    .scaledFont(size: 9, weight: .semibold)
                    .foregroundStyle(d.above < d.previousAbove ? GlucoseRange.inRange.color : .orange)
            }
            if abs(d.below - d.previousBelow) >= 0.01 {
                Text("Time low: \(Int((d.previousBelow * 100).rounded()))% → \(Int((d.below * 100).rounded()))%")
                    .scaledFont(size: 9, weight: .semibold)
                    .foregroundStyle(d.below <= d.previousBelow ? GlucoseRange.inRange.color : .orange)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func labList(_ labs: [A1cLab]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lab results")
                .scaledFont(size: 12, weight: .bold)
            ForEach(labs.reversed()) { lab in
                Button { deleting = lab } label: {
                    HStack {
                        Text(String(format: "%.1f%%", locale: .current, lab.percent))
                            .scaledFont(size: 13, weight: .bold, design: .rounded)
                        Text(lab.date.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits)))
                            .scaledFont(size: 11)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(lab.offset.map { LF("%@%.1f vs GMI", $0 >= 0 ? "+" : "−", abs($0)) } ?? L("no data then"))
                            .scaledFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Deletes it")
            }
            Button { sheet = .lab } label: {
                Label("Add lab result", systemImage: "plus")
                    .scaledFont(size: 14, weight: .semibold)
                    .frame(maxWidth: .infinity)
            }
            .tint(GlucoseRange.inRange.color)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A bar from the middle: left and green for a part that brought A1c down,
/// right and amber for one that pushed it up.
private struct DriverBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            let width = max(2, half * min(1, abs(fraction)))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1))
                Rectangle().fill(.white.opacity(0.3)).frame(width: 1).offset(x: half)
                Capsule()
                    .fill(fraction < 0 ? GlucoseRange.inRange.color : .orange)
                    .frame(width: width)
                    .offset(x: fraction < 0 ? half - width : half)
            }
        }
    }
}

/// The estimate at the end of each week over the year, lab results as dots, the goal dashed.
private struct YearChart: View {
    let points: [(date: Date, percent: Double)]
    let labs: [A1cLab]
    let goal: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Over the year")
                .scaledFont(size: 12, weight: .bold)
            if points.count < 2 {
                Text("Builds up week by week as readings are kept.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
            } else {
                let since = points.first!.date
                let values = points.map(\.percent) + labs.map(\.percent) + (goal.map { [$0] } ?? [])
                Chart {
                    ForEach(points, id: \.date) { p in
                        LineMark(x: .value("Week", p.date), y: .value("A1c", p.percent))
                            .foregroundStyle(GlucoseRange.inRange.color)
                            .interpolationMethod(.catmullRom)
                    }
                    ForEach(labs.filter { $0.date >= since }) { lab in
                        PointMark(x: .value("Lab", lab.date), y: .value("A1c", lab.percent))
                            .foregroundStyle(.white)
                            .symbolSize(30)
                    }
                    if let goal {
                        RuleMark(y: .value("Goal", goal))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: (floor(values.min()! * 2) / 2)...(ceil(values.max()! * 2) / 2))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month, count: 3)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine()
                        AxisValueLabel { if let d = v.as(Double.self) { Text(String(format: "%.1f", locale: .current, d)) } }
                    }
                }
                .frame(height: 90)
                Text(goal != nil ? "Line: estimate · dots: lab results · dashes: goal" : "Line: estimate · dots: lab results")
                    .scaledFont(size: 8)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .cardSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.isEmpty ? L("No yearly history yet")
                            : LF("A1c over the year, from %.1f to %.1f percent", points.first!.percent, points.last!.percent))
    }
}

struct LabEntryView: View {
    @Environment(\.dismiss) private var dismiss
    let slots: [GlucoseReading]
    let suggested: Double?
    let onSave: () -> Void
    @State private var percent = 7.0
    @State private var date = Date.now

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Lab A1c")
                    .scaledFont(size: 15, weight: .bold)
                Stepper(value: $percent, in: 4...14, step: 0.1) {
                    Text(String(format: "%.1f%%", locale: .current, percent))
                        .scaledFont(size: 22, weight: .heavy, design: .rounded)
                        .monospacedDigit()
                }
                Text("Taken on")
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(.secondary)
                DatePicker("Taken on", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .labelsHidden()
                    .frame(height: 64)
                Button("Save") {
                    // Rounded to a tenth, as labs report it.
                    A1cPlan.addLab(percent: (percent * 10).rounded() / 10, date: date, slots: slots)
                    onSave()
                    dismiss()
                }
                .tint(GlucoseRange.inRange.color)
                Text("Matched against the 90 days before it, when the watch has 14+ days of them.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .onAppear { percent = ((A1cPlan.labs.last?.percent ?? suggested ?? 7) * 10).rounded() / 10 }
    }
}

private struct NextLabView: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: () -> Void
    @State private var date = Date.now.addingTimeInterval(42 * 86_400)

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Next lab")
                    .scaledFont(size: 15, weight: .bold)
                DatePicker("Date", selection: $date, in: Date.now...Date.now.addingTimeInterval(90 * 86_400),
                           displayedComponents: .date)
                    .labelsHidden()
                    .frame(height: 64)
                Button("Save") {
                    A1cPlan.nextLab = Calendar.current.startOfDay(for: date).addingTimeInterval(9 * 3600)
                    onSave()
                    dismiss()
                }
                .tint(GlucoseRange.inRange.color)
                if A1cPlan.nextLab != nil {
                    Button("Clear", role: .destructive) {
                        A1cPlan.nextLab = nil
                        onSave()
                        dismiss()
                    }
                }
                Text("Up to 90 days ahead. Two days after it, you get a reminder to add the result.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { if let next = A1cPlan.nextLab, next > .now { date = next } }
    }
}

private struct GoalView: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: () -> Void
    @State private var goal = 7.0

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("A1c goal")
                    .scaledFont(size: 15, weight: .bold)
                Stepper(value: $goal, in: 5...10, step: 0.1) {
                    Text(String(format: "%.1f%%", locale: .current, goal))
                        .scaledFont(size: 22, weight: .heavy, design: .rounded)
                        .monospacedDigit()
                }
                Button("Save") {
                    A1cPlan.goal = (goal * 10).rounded() / 10
                    onSave()
                    dismiss()
                }
                .tint(GlucoseRange.inRange.color)
                if A1cPlan.goal != nil {
                    Button("Turn off", role: .destructive) {
                        A1cPlan.goal = nil
                        onSave()
                        dismiss()
                    }
                }
                Text("Under 7% is the usual adult goal; yours may differ. Agree it with your care team.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .onAppear { goal = A1cPlan.goal ?? 7 }
    }
}
