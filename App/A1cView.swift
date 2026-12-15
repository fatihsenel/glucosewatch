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
            let result = await Task.detached { () -> (A1cSummary?, [A1cLab], [(date: Date, percent: Double)]) in
                let summary = A1cSource.summary(slots: slots, now: now)
                let points = DailyLog.trail(A1cSource.days(), now: now, offset: summary?.offset ?? 0)
                return (summary, A1cSource.labs(slots: slots), points)
            }.value
            (summary, labs, points) = result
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
        .pageTitle("A1c", icon: "drop.circle.fill", color: GlucoseRange.inRange.color, back: true)
        .pageBackground(GlucoseRange.inRange.color.opacity(0.5), for: .navigation)
    }

    private func changed() {
        revision += 1
        WidgetCenter.shared.reloadTimelines(ofKind: A1cWidgetKind.kind)
    }

    private func header(_ s: A1cSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "%.1f%%", s.percent))
                .scaledFont(size: 38, weight: .heavy, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(A1cStyle.color(s.percent).gradient)
            Text("\(Int(s.mmolPerMol.rounded())) mmol/mol · \(Int(s.estimate.daysOfData.rounded())) days of data")
                .scaledFont(size: 11, weight: .semibold)
                .foregroundStyle(.secondary)
            if let lab = s.calibration, let offset = lab.offset {
                Text(String(format: "GMI %.1f%%, %@%.1f to match your %@ lab", s.estimate.percent,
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
                    Text("\(next.formatted(.dateTime.month(.abbreviated).day())) · \(weeks < 2 ? "in \(max(1, Int((next.timeIntervalSince(now) / 86_400).rounded(.up)))) days" : "in \(weeks) weeks")")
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
                    Label(String(format: "Goal %.1f%%", goal), systemImage: "target")
                        .scaledFont(size: 12, weight: .bold)
                    if needed < RangeBand.veryLowLimit + 16 {
                        Text("Out of reach\(s.nextLab != nil ? " by the next lab" : ""). Aim for the one after.")
                            .scaledFont(size: 11)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Keep your average under \(store.unit.format(needed)) \(store.unit.label)\(s.nextLab != nil ? " until the lab" : "").")
                            .scaledFont(size: 11)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let recent = s.recentMean, let onTrack = s.onTrack {
                        Label("Last 2 weeks: \(store.unit.format(recent))", systemImage: onTrack ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(onTrack ? GlucoseRange.inRange.color : .orange)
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

    private func labList(_ labs: [A1cLab]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lab results")
                .scaledFont(size: 12, weight: .bold)
            ForEach(labs.reversed()) { lab in
                Button { deleting = lab } label: {
                    HStack {
                        Text(String(format: "%.1f%%", lab.percent))
                            .scaledFont(size: 13, weight: .bold, design: .rounded)
                        Text(lab.date.formatted(.dateTime.month(.abbreviated).day().year(.twoDigits)))
                            .scaledFont(size: 11)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(lab.offset.map { String(format: "%@%.1f vs GMI", $0 >= 0 ? "+" : "−", abs($0)) } ?? "no data then")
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
                        AxisValueLabel { if let d = v.as(Double.self) { Text(String(format: "%.1f", d)) } }
                    }
                }
                .frame(height: 90)
                Text("Line: estimate · dots: lab results\(goal != nil ? " · dashes: goal" : "")")
                    .scaledFont(size: 8)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .cardSurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.isEmpty ? "No yearly history yet"
                            : String(format: "A1c over the year, from %.1f to %.1f percent", points.first!.percent, points.last!.percent))
    }
}

private struct LabEntryView: View {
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
                    Text(String(format: "%.1f%%", percent))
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
                Text("Up to 90 days ahead.")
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
                    Text(String(format: "%.1f%%", goal))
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
