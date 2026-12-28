import SwiftUI
import Charts

/// Two A4 pages for a clinic visit: the AGP summary, then the last 14 days one by one.
/// White background and fixed colours so it prints well; no account email.
enum DoctorReport {
    static let pageSize = CGSize(width: 595, height: 842)

    struct Input {
        let name: String
        let unit: GlucoseUnit
        let low: Double
        let high: Double
        let readings: [GlucoseReading]
        let events: [LoggedEvent]
        let end: Date
        let report: PeriodReport
        var comparison: PeriodComparison? = nil
        var a1c: A1cSummary? = nil
    }

    /// Writes the PDF and returns its URL, or nil when it couldn't be made.
    @MainActor
    static func write(_ input: Input, to url: URL) -> URL? {
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        let pages: [AnyView] = [AnyView(SummaryPage(input: input)), AnyView(DaysPage(input: input))]
        for page in pages {
            let renderer = ImageRenderer(content: page
                .frame(width: pageSize.width, height: pageSize.height)
                .background(Color.white)
                .environment(\.colorScheme, .light))
            renderer.proposedSize = ProposedViewSize(pageSize)
            context.beginPDFPage(nil)
            renderer.render { _, draw in draw(context) }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    // MARK: Print colours

    static let green = Color(red: 0.16, green: 0.62, blue: 0.36)
    static let lightGreen = Color(red: 0.55, green: 0.80, blue: 0.62)
    static let red = Color(red: 0.80, green: 0.15, blue: 0.15)
    static let darkRed = Color(red: 0.55, green: 0.05, blue: 0.05)
    static let yellow = Color(red: 0.93, green: 0.70, blue: 0.10)
    static let orange = Color(red: 0.90, green: 0.45, blue: 0.10)
    static let ink = Color(white: 0.1)
    static let muted = Color(white: 0.45)

    static func color(_ band: RangeBand) -> Color {
        switch band {
        case .veryLow: return darkRed
        case .low: return red
        case .inRange: return green
        case .high: return yellow
        case .veryHigh: return orange
        }
    }
}

// MARK: - Page 1

private struct SummaryPage: View {
    let input: DoctorReport.Input

    var body: some View {
        let report = input.report
        let stats = report.stats
        let unit = input.unit
        VStack(alignment: .leading, spacing: 14) {
            ReportHeader(input: input, title: L("Glucose summary (AGP)"))

            HStack(alignment: .top, spacing: 18) {
                // Time in range, stacked like the AGP report.
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(L("Time in ranges"))
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 1) {
                            ForEach(RangeBand.allCases.reversed().filter { stats.share($0) >= 0.005 }, id: \.self) { band in
                                Rectangle().fill(DoctorReport.color(band))
                                    .frame(width: 26, height: max(2, 180 * stats.share(band)))
                            }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(RangeBand.allCases.reversed(), id: \.self) { band in
                                HStack(spacing: 6) {
                                    Text("\(Int((stats.share(band) * 100).rounded()))%")
                                        .font(.system(size: 14, weight: .bold))
                                        .frame(width: 42, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(band.name).font(.system(size: 10, weight: .semibold))
                                        Text(bandRange(band)).font(.system(size: 8)).foregroundStyle(DoctorReport.muted)
                                    }
                                }
                                .foregroundStyle(band == .inRange ? DoctorReport.green : DoctorReport.ink)
                            }
                        }
                    }
                }
                .frame(width: 230, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(L("Glucose statistics"))
                    StatRow(L("Average glucose"), "\(unit.format(stats.mean)) \(unit.label)")
                    StatRow(L("Glucose management indicator (GMI)"), String(format: "%.1f%%", locale: .current, stats.gmi))
                    if let a1c = input.a1c {
                        StatRow(L("Estimated A1c, 90 days weighted"), String(format: "%.1f%%", locale: .current, a1c.percent),
                                note: a1c.calibration.map { L("matched to lab of \($0.date.formatted(date: .abbreviated, time: .omitted))") }
                                    ?? L("GMI, \(Int(a1c.estimate.daysOfData.rounded())) days of data"))
                        if let lab = a1c.lastLab {
                            StatRow(L("Last lab A1c"), String(format: "%.1f%%", locale: .current, lab.percent),
                                    note: lab.date.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    StatRow(L("Coefficient of variation (CV)"), L("\(Int(stats.cv.rounded()))%"), note: L("target ≤ 36%"))
                    StatRow(L("Low episodes (< \(unit.format(input.low)))"), "\(report.lowEpisodes)")
                    if let carbs = report.carbsPerDay { StatRow(L("Carbs logged"), L("\(Int(carbs.rounded())) g/day")) }
                    if let insulin = report.insulinPerDay { StatRow(L("Insulin logged"), LF("%.1f U/day", insulin)) }
                    StatRow(L("Days with data"), L("\(report.daysWithData) of \(report.days)"))
                    StatRow(L("Data coverage"), L("\(Int((report.coverage * 100).rounded()))%"),
                            note: report.coverage < 0.7 ? L("below 70%: interpret with care") : nil)
                    if let c = input.comparison {
                        StatRow(L("Previous \(report.days) days in range"),
                                L("\(Int((c.previous.stats.share(.inRange) * 100).rounded()))%"),
                                note: c.summary(unit: unit))
                    }
                }
            }

            SectionTitle(L("Ambulatory glucose profile · \(report.days) days folded onto one day"))
            AGPChart(input: input)
                .frame(height: 300)
            HStack(spacing: 14) {
                Legend(color: DoctorReport.green.opacity(0.18), text: "5–95%")
                Legend(color: DoctorReport.green.opacity(0.40), text: "25–75%")
                Legend(color: DoctorReport.ink, text: L("Median"), line: true)
                Legend(color: DoctorReport.green, text: L("Target \(unit.format(input.low))–\(unit.format(input.high)) \(unit.label)"), line: true)
            }
            Spacer(minLength: 0)
            ReportFooter()
        }
        .padding(36)
        .foregroundStyle(DoctorReport.ink)
    }

    private func bandRange(_ band: RangeBand) -> String {
        let u = input.unit
        switch band {
        case .veryLow: return "< \(u.format(RangeBand.veryLowLimit))"
        case .low: return "\(u.format(RangeBand.veryLowLimit))–\(u.format(input.low - 1))"
        case .inRange: return "\(u.format(input.low))–\(u.format(input.high))"
        case .high: return "\(u.format(input.high + 1))–\(u.format(RangeBand.veryHighLimit))"
        case .veryHigh: return "> \(u.format(RangeBand.veryHighLimit))"
        }
    }
}

private struct AGPChart: View {
    let input: DoctorReport.Input

    var body: some View {
        let start = input.end.addingTimeInterval(-Double(input.report.days) * 86_400)
        let slots = GlucoseStats.bucketed(input.readings.filter { $0.date > start && $0.date <= input.end })
        let bins = AGP.bins(slots, low: input.low, high: input.high)
        let u = input.unit
        let top = max(300, (bins.map(\.p95).max() ?? 0) + 20)
        Chart {
            RectangleMark(xStart: .value("", 0.0), xEnd: .value("", 24.0),
                          yStart: .value("", u.convert(input.low)), yEnd: .value("", u.convert(input.high)))
                .foregroundStyle(DoctorReport.green.opacity(0.06))
            ForEach(bins) { b in
                AreaMark(x: .value("Hour", b.hour), yStart: .value("p5", u.convert(b.p5)), yEnd: .value("p95", u.convert(b.p95)),
                         series: .value("band", "outer"))
                    .foregroundStyle(DoctorReport.green.opacity(0.18))
                    .interpolationMethod(.monotone)
            }
            ForEach(bins) { b in
                AreaMark(x: .value("Hour", b.hour), yStart: .value("p25", u.convert(b.p25)), yEnd: .value("p75", u.convert(b.p75)),
                         series: .value("band", "inner"))
                    .foregroundStyle(DoctorReport.green.opacity(0.40))
                    .interpolationMethod(.monotone)
            }
            ForEach(bins) { b in
                LineMark(x: .value("Hour", b.hour), y: .value("Median", u.convert(b.p50)), series: .value("line", "median"))
                    .foregroundStyle(DoctorReport.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
            }
            RuleMark(y: .value("Low", u.convert(input.low))).foregroundStyle(DoctorReport.green).lineStyle(StrokeStyle(lineWidth: 1))
            RuleMark(y: .value("High", u.convert(input.high))).foregroundStyle(DoctorReport.green).lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: u.convert(40)...u.convert(top))
        .chartXAxis {
            AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21, 24]) { v in
                AxisGridLine().foregroundStyle(Color(white: 0.85))
                AxisValueLabel { Text(hourLabel(v.as(Double.self) ?? 0)).font(.system(size: 9)).foregroundStyle(DoctorReport.muted) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: yTicks(u)) { v in
                AxisGridLine().foregroundStyle(Color(white: 0.9))
                AxisValueLabel { Text(u == .mgdl ? String(Int(v.as(Double.self) ?? 0)) : String(format: "%.1f", locale: .current, v.as(Double.self) ?? 0))
                    .font(.system(size: 9)).foregroundStyle(DoctorReport.muted) }
            }
        }
    }

    private func yTicks(_ u: GlucoseUnit) -> [Double] {
        [54.0, 70, 180, 250, 350].map { u.convert($0) }
    }
}

private func hourLabel(_ h: Double) -> String {
    let hour = Int(h) % 24
    return String(format: "%02d:00", hour)
}

// MARK: - Page 2

private struct DaysPage: View {
    let input: DoctorReport.Input

    var body: some View {
        let calendar = Calendar.current
        let lastDay = calendar.startOfDay(for: input.end)
        let days = (0..<input.report.days).map { calendar.date(byAdding: .day, value: -$0, to: lastDay)! }
        VStack(alignment: .leading, spacing: 10) {
            ReportHeader(input: input, title: L("Daily glucose"))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 8) {
                ForEach(days, id: \.self) { day in
                    DayChart(input: input, day: day)
                        .frame(height: 74)
                }
            }
            HStack(spacing: 14) {
                Legend(color: DoctorReport.orange, text: L("Carbs (g)"), dot: true)
                Legend(color: Color(red: 0.15, green: 0.45, blue: 0.85), text: L("Insulin (U)"), dot: true)
                Legend(color: DoctorReport.red, text: L("Low treatment"), dot: true)
                Legend(color: DoctorReport.green.opacity(0.15), text: L("Target range"))
            }
            Spacer(minLength: 0)
            ReportFooter()
        }
        .padding(36)
        .foregroundStyle(DoctorReport.ink)
    }
}

private struct DayChart: View {
    let input: DoctorReport.Input
    let day: Date

    var body: some View {
        let end = day.addingTimeInterval(86_400)
        let points = input.readings.filter { $0.date >= day && $0.date < end }.sorted { $0.date < $1.date }
        let slots = GlucoseStats.bucketed(points)
        let events = input.events.filter { $0.date >= day && $0.date < end && ($0.kind == .meal || $0.kind == .insulin) }
        let u = input.unit
        let inRange = slots.isEmpty ? nil : Int((Double(slots.filter { $0.mgdl >= input.low && $0.mgdl <= input.high }.count) / Double(slots.count) * 100).rounded())
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size: 9, weight: .bold))
                Spacer()
                Text(inRange.map { "\($0)% in range" } ?? "no data")
                    .font(.system(size: 8))
                    .foregroundStyle(inRange == nil ? DoctorReport.muted : DoctorReport.green)
            }
            Chart {
                RectangleMark(xStart: .value("", day), xEnd: .value("", end),
                              yStart: .value("", u.convert(input.low)), yEnd: .value("", u.convert(input.high)))
                    .foregroundStyle(DoctorReport.green.opacity(0.15))
                ForEach(points, id: \.date) { r in
                    LineMark(x: .value("Time", r.date), y: .value("Glucose", u.convert(min(max(r.mgdl, 40), 350))))
                        .foregroundStyle(DoctorReport.ink)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                ForEach(events) { e in
                    PointMark(x: .value("Time", e.date), y: .value("", u.convert(e.kind == .insulin ? 330 : 60)))
                        .foregroundStyle(eventColor(e))
                        .symbolSize(18)
                        .annotation(position: e.kind == .insulin ? .bottom : .top, spacing: 0) {
                            Text(amount(e)).font(.system(size: 6)).foregroundStyle(eventColor(e))
                        }
                }
            }
            .chartXScale(domain: day...end)
            .chartYScale(domain: u.convert(40)...u.convert(350))
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18].map { day.addingTimeInterval(Double($0) * 3600) }) { v in
                    AxisGridLine().foregroundStyle(Color(white: 0.88))
                    AxisValueLabel {
                        Text(v.as(Date.self).map { String(format: "%02d", Calendar.current.component(.hour, from: $0)) } ?? "")
                            .font(.system(size: 6)).foregroundStyle(DoctorReport.muted)
                    }
                }
            }
            .chartYAxis(.hidden)
        }
        .padding(4)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(white: 0.85), lineWidth: 0.5))
    }

    private func eventColor(_ e: LoggedEvent) -> Color {
        if e.kind == .insulin { return Color(red: 0.15, green: 0.45, blue: 0.85) }
        return e.text == LowTreatment.eventText ? DoctorReport.red : DoctorReport.orange
    }

    private func amount(_ e: LoggedEvent) -> String {
        guard let a = e.amount else { return "" }
        return a.rounded() == a ? String(Int(a)) : String(format: "%.1f", locale: .current, a)
    }
}

// MARK: - Shared pieces

private struct ReportHeader: View {
    let input: DoctorReport.Input
    let title: String

    var body: some View {
        let start = input.end.addingTimeInterval(-Double(input.report.days) * 86_400)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 20, weight: .bold))
                Spacer()
                if !input.name.isEmpty {
                    Text(input.name).font(.system(size: 13, weight: .semibold))
                }
            }
            Text("\(start.formatted(date: .long, time: .omitted)) – \(input.end.formatted(date: .long, time: .omitted)) · \(input.report.days) days")
                .font(.system(size: 10))
                .foregroundStyle(DoctorReport.muted)
            Rectangle().fill(Color(white: 0.8)).frame(height: 0.5).padding(.top, 4)
        }
    }
}

private struct ReportFooter: View {
    var body: some View {
        Text("Generated \(Date.now.formatted(date: .abbreviated, time: .shortened)) by the Glucose watch app from FreeStyle Libre data shared through LibreLinkUp, averaged into 15-minute slots. Carbs and insulin are as logged by the user. Not a medical device.")
            .font(.system(size: 7.5))
            .foregroundStyle(DoctorReport.muted)
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased(with: .current)).font(.system(size: 9, weight: .bold)).foregroundStyle(DoctorReport.muted)
    }
}

private struct StatRow: View {
    let title: String
    let value: String
    var note: String?
    init(_ title: String, _ value: String, note: String? = nil) { self.title = title; self.value = value; self.note = note }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 10))
                if let note { Text(note).font(.system(size: 8)).foregroundStyle(DoctorReport.muted) }
            }
            Spacer()
            Text(value).font(.system(size: 11, weight: .bold))
        }
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.9)).frame(height: 0.5) }
    }
}

private struct Legend: View {
    let color: Color
    let text: String
    var line = false
    var dot = false

    var body: some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            else if line { Rectangle().fill(color).frame(width: 14, height: 2) }
            else { Rectangle().fill(color).frame(width: 14, height: 8) }
            Text(text).font(.system(size: 8)).foregroundStyle(DoctorReport.muted)
        }
    }
}
