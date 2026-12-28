import SwiftUI

/// 14-day summary in the usual clinic format, shareable as text or an image.
struct ReportView: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var image: Image?
    @State private var pdf: URL?
    @State private var csv: URL?

    var body: some View {
        ScrollView {
            if let snapshot = store.snapshot,
               let report = PeriodReport(days: 14, end: .now, readings: store.timeline,
                                         low: snapshot.targetLow, high: snapshot.targetHigh, events: store.events) {
                let comparison = PeriodComparison(days: 14, end: .now,
                                                  readings: HistoryStore.slots(days: 28, recent: store.timeline),
                                                  low: snapshot.targetLow, high: snapshot.targetHigh, events: store.events)
                VStack(alignment: .leading, spacing: 10) {
                    ReportSummary(report: report, unit: store.unit, snapshot: snapshot)
                    if let comparison { CompareCard(comparison: comparison, unit: store.unit) }

                    ShareLink(item: report.shareText(unit: store.unit, name: snapshot.patientName),
                              subject: Text("Glucose report"),
                              preview: SharePreview("Glucose report")) {
                        Label("Share as text", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    if let image {
                        ShareLink(item: image, preview: SharePreview("Glucose report", image: image)) {
                            Label("Share as image", systemImage: "photo")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if let pdf {
                        ShareLink(item: pdf, preview: SharePreview("Doctor report (PDF)")) {
                            Label("Doctor report · PDF", systemImage: "doc.richtext")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if let csv {
                        ShareLink(item: csv, preview: SharePreview("Readings (CSV)")) {
                            Label("Raw data · CSV", systemImage: "tablecells")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, 4)
                .task {
                    image = render(report, snapshot: snapshot)
                    exportFiles(report, snapshot: snapshot, comparison: comparison)
                }
            } else {
                Text("Not enough data for a report yet. It needs at least 12 hours of readings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .pageTitle(L("Report"), icon: "doc.text.fill", color: GlucoseRange.inRange.color, back: true)
        .pageBackground(GlucoseRange.inRange.color.opacity(0.5), for: .navigation)
    }

    /// Writes the PDF and CSV to a temporary folder, replacing earlier copies.
    @MainActor
    private func exportFiles(_ report: PeriodReport, snapshot: GlucoseSnapshot, comparison: PeriodComparison?) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = DoctorReport.Input(name: snapshot.patientName, unit: store.unit,
                                       low: snapshot.targetLow, high: snapshot.targetHigh,
                                       readings: store.timeline, events: store.events,
                                       end: report.end, report: report, comparison: comparison,
                                       a1c: A1cSource.slots(HistoryStore.slots(days: A1cEstimate.days, recent: store.timeline))
                                           .flatMap { A1cSource.summary(slots: $0, now: report.end) })
        pdf = DoctorReport.write(input, to: folder.appendingPathComponent(DataExport.fileName("glucose-report", ext: "pdf", date: report.end)))
        let csvURL = folder.appendingPathComponent(DataExport.fileName("glucose-data", ext: "csv", date: report.end))
        let text = DataExport.csv(readings: store.timeline, events: store.events, from: report.start, to: report.end)
        csv = (try? text.write(to: csvURL, atomically: true, encoding: .utf8)) != nil ? csvURL : nil
    }

    @MainActor
    private func render(_ report: PeriodReport, snapshot: GlucoseSnapshot) -> Image? {
        let card = ReportSummary(report: report, unit: store.unit, snapshot: snapshot, showsName: true)
            .padding(14)
            .frame(width: 300)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

struct ReportSummary: View {
    let report: PeriodReport
    let unit: GlucoseUnit
    let snapshot: GlucoseSnapshot
    var showsName = false

    var body: some View {
        let stats = report.stats
        VStack(alignment: .leading, spacing: 8) {
            if showsName {
                Text(L("Glucose report") + (snapshot.patientName.isEmpty ? "" : " · \(snapshot.patientName)"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
            }
            Text("\(report.start.formatted(.dateTime.month(.abbreviated).day())) – \(report.end.formatted(.dateTime.month(.abbreviated).day()))")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(.white)
            Text("Data on \(report.daysWithData) of \(report.days) days · \(Int((report.coverage * 100).rounded()))% coverage")
                .scaledFont(size: 10)
                .foregroundStyle(report.coverage < 0.7 ? .orange : .secondary)

            HStack(alignment: .firstTextBaseline) {
                Text("\(report.inRangePercent)%")
                    .scaledFont(size: 34, weight: .heavy, design: .rounded)
                    .foregroundStyle(GlucoseRange.inRange.color.gradient)
                Text("in range \(unit.format(snapshot.targetLow))–\(unit.format(snapshot.targetHigh))")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            BandBar(stats: stats).frame(height: 10)
            BandLegend(stats: stats)

            HStack(spacing: 6) {
                StatTile(title: L("AVG"), value: unit.format(stats.mean),
                         tint: RangeBand(stats.mean, low: snapshot.targetLow, high: snapshot.targetHigh).color)
                StatTile(title: L("GMI"), value: String(format: "%.1f%%", locale: .current, stats.gmi), tint: .white)
                StatTile(title: L("CV"), value: L("\(Int(stats.cv.rounded()))%"),
                         tint: stats.cv <= 36 ? GlucoseRange.inRange.color : GlucoseRange.high.color)
            }

            VStack(alignment: .leading, spacing: 3) {
                row(L("Low episodes"), "\(report.lowEpisodes)")
                if let carbs = report.carbsPerDay { row(L("Carbs logged"), L("\(Int(carbs.rounded())) g/day")) }
                if let insulin = report.insulinPerDay { row(L("Insulin logged"), LF("%.1f U/day", insulin)) }
            }

            Text("15-minute slots from LibreLinkUp follower data. GMI is reliable with 14 days at 70%+ coverage. Not a medical device.")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).foregroundStyle(.white)
        }
        .scaledFont(size: 12)
    }
}

/// This 14 days against the 14 before.
struct CompareCard: View {
    let comparison: PeriodComparison
    let unit: GlucoseUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("vs previous \(comparison.current.days) days")
                .scaledFont(size: 13, weight: .bold, design: .rounded)
            ForEach(comparison.changes(unit: unit)) { c in
                HStack(spacing: 4) {
                    Image(systemName: symbol(c.direction))
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(color(c.direction))
                        .frame(width: 12)
                    Text(c.title).scaledFont(size: 11)
                    Spacer(minLength: 2)
                    Text(c.before).scaledFont(size: 11).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").scaledFont(size: 8).foregroundStyle(.secondary)
                    Text(c.now).scaledFont(size: 12, weight: .bold, design: .rounded)
                        .foregroundStyle(color(c.direction))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(c.title): \(c.now), was \(c.before), \(words(c.direction))")
            }
            if comparison.previous.coverage < 0.7 {
                Text("The previous period has \(Int((comparison.previous.coverage * 100).rounded()))% coverage.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.orange)
            }
        }
        .padding(8)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
    }

    private func symbol(_ d: PeriodComparison.Change.Direction) -> String {
        switch d {
        case .better: return "checkmark.circle.fill"
        case .worse: return "exclamationmark.circle.fill"
        case .same: return "equal.circle"
        }
    }

    private func color(_ d: PeriodComparison.Change.Direction) -> Color {
        switch d {
        case .better: return GlucoseRange.inRange.color
        case .worse: return GlucoseRange.high.color
        case .same: return .white
        }
    }

    private func words(_ d: PeriodComparison.Change.Direction) -> String {
        switch d {
        case .better: return L("better")
        case .worse: return L("worse")
        case .same: return L("about the same")
        }
    }
}
