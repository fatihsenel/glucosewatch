import SwiftUI
import Charts

/// Early mornings over the last two weeks: the typical 02:00–08:00 curve and
/// whether it climbs before breakfast with nothing logged.
struct DawnCard: View {
    @EnvironmentObject private var store: GlucoseStore
    @State private var finding: DawnRise.Finding?
    @State private var loaded = false

    var body: some View {
        Group {
            if let f = finding {
                card(f)
            } else if loaded {
                EmptyView()
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: store.snapshot?.current.date) {
            let readings = store.timeline, events = store.events, low = store.snapshot?.targetLow ?? 70
            finding = await Task.detached { DawnRise.analyze(readings: readings, low: low, events: events) }.value
            loaded = true
        }
    }

    private func card(_ f: DawnRise.Finding) -> some View {
        let tint: Color = f.found ? .orange : GlucoseRange.inRange.color
        let unit = store.unit
        let values = f.curve.map(\.mgdl)
        let lo = (values.min() ?? 80) - 10, hi = (values.max() ?? 160) + 10
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "sunrise.fill").foregroundStyle(tint)
                Text(f.found ? "Dawn rise" : "Early mornings")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(f.rising.count) of \(f.nights.count) nights")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if f.found, let rise = f.typicalRise {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("+\(unit.format(rise))")
                        .scaledFont(size: 24, weight: .heavy, design: .rounded)
                        .foregroundStyle(tint.gradient)
                    Text("\(unit.label) before breakfast")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
            }
            Chart {
                RectangleMark(xStart: .value("From", DawnRise.nadirHours.start * 60),
                              xEnd: .value("To", DawnRise.nadirHours.end * 60))
                    .foregroundStyle(.indigo.opacity(0.15))
                RectangleMark(xStart: .value("From", DawnRise.morningHours.start * 60),
                              xEnd: .value("To", DawnRise.morningHours.end * 60))
                    .foregroundStyle(tint.opacity(0.15))
                ForEach(f.curve, id: \.minute) { p in
                    AreaMark(x: .value("Time", p.minute), yStart: .value("Base", lo), yEnd: .value("Glucose", p.mgdl))
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Time", p.minute), y: .value("Glucose", p.mgdl))
                        .foregroundStyle(tint)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
            }
            .chartXScale(domain: DawnRise.nadirHours.start * 60...DawnRise.morningHours.end * 60)
            .chartYScale(domain: lo...hi)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [120, 240, 360, 480]) { v in
                    AxisValueLabel {
                        if let m = v.as(Int.self) { Text(DawnRise.clock(m)).scaledFont(size: 8) }
                    }
                }
            }
            .frame(height: 50)
            .accessibilityHidden(true)
            Text(f.text(unit: unit))
                .scaledFont(size: 10)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: 14, opacity: 0.08)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(f.found ? "Dawn rise" : "Early mornings")
        .accessibilityValue(f.text(unit: unit))
    }
}
