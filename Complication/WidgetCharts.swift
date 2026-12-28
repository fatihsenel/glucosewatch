import SwiftUI
import Charts
import WidgetKit

/// The glucose line for widget charts, broken where the sensor dropped out
/// (one series per stretch), with a faint dashed bridge across each gap.
struct GapLine: ChartContent {
    let points: [GlucoseReading]
    var width: CGFloat = 2
    let tint: Color
    /// mg/dL to the chart's unit.
    var value: (Double) -> Double = { $0 }

    var body: some ChartContent {
        ForEach(Array(ReadingGaps.segments(points).enumerated()), id: \.offset) { index, segment in
            ForEach(segment, id: \.date) { r in
                LineMark(x: .value("Time", r.date), y: .value("Glucose", value(r.mgdl)),
                         series: .value("Series", "line \(index)"))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: width, lineCap: .round))
                    .foregroundStyle(tint)
                    .symbol(.circle)
                    .symbolSize(segment.count == 1 ? width * 6 : 0)
            }
        }
        ForEach(Array(ReadingGaps.gaps(points).enumerated()), id: \.offset) { index, gap in
            ForEach([gap.from, gap.to], id: \.date) { r in
                LineMark(x: .value("Time", r.date), y: .value("Glucose", value(r.mgdl)),
                         series: .value("Series", "gap \(index)"))
                    .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1.5, 3]))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}

// MARK: - Week mosaic

struct MosaicEntry: TimelineEntry {
    let date: Date
    let days: [WeekMosaic.Day]
    let low: Double
    let high: Double
}

struct MosaicProvider: TimelineProvider {
    func placeholder(in context: Context) -> MosaicEntry {
        // A gentle sample week, so the gallery shows what the widget looks like.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = (0..<7).reversed().map { back -> WeekMosaic.Day in
            let start = calendar.date(byAdding: .day, value: -back, to: today)!
            let slots = (0..<96).map { i -> GlucoseReading in
                let t = Double(i) / 96
                let v = 130 + 45 * sin(t * 2 * .pi * 3 + Double(back)) + Double(back * 4)
                return GlucoseReading(mgdl: v, trend: .unknown, date: start.addingTimeInterval(Double(i) * 900))
            }
            return WeekMosaic.Day(start: start, slots: slots, inRange: [0.82, 0.64, 0.91, 0.48, 0.77, 0.86, 0.72][back])
        }
        return MosaicEntry(date: .now, days: days, low: 70, high: 180)
    }

    func getSnapshot(in context: Context, completion: @escaping (MosaicEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MosaicEntry>) -> Void) {
        let now = Date.now
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400 + 60)
        completion(Timeline(entries: [entry(at: now)],
                            policy: .after(min(now.addingTimeInterval(30 * 60), midnight))))
    }

    private func entry(at now: Date) -> MosaicEntry {
        let snapshot = ReadingCache.load()?.applyingUserTargets()
        let low = snapshot?.targetLow ?? 70, high = snapshot?.targetHigh ?? 180
        return MosaicEntry(date: now, days: WeekMosaic.days(HistoryStore.load(), now: now, low: low, high: high),
                           low: low, high: high)
    }
}

struct WeekMosaicWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseWeekMosaic", provider: MosaicProvider()) { entry in
            WeekMosaicWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.stats)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.20), .black],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Last 7 Days")
        .description("Each day's curve, coloured by its time in range.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct WeekMosaicWidgetView: View {
    let entry: MosaicEntry

    var body: some View {
        HStack(spacing: 2) {
            ForEach(entry.days, id: \.start) { day in
                let grade = WeekMosaic.grade(day.inRange)
                VStack(spacing: 1) {
                    MiniCurve(slots: day.slots, start: day.start, low: entry.low, high: entry.high)
                        .stroke(grade.color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                        .background {
                            GeometryReader { geo in
                                let top = MiniCurve.y(entry.high, low: entry.low, high: entry.high, in: geo.size.height)
                                let bottom = MiniCurve.y(entry.low, low: entry.low, high: entry.high, in: geo.size.height)
                                Rectangle()
                                    .fill(ColorTheme.current.inRange.opacity(0.16))
                                    .frame(height: max(bottom - top, 1))
                                    .offset(y: top)
                            }
                        }
                        .widgetAccentable()
                    Text(day.inRange.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(grade.color)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(day.start.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Calendar.current.isDate(day.start, inSameDayAs: entry.date) ? .white : .secondary)
                }
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(grade.color.opacity(day.inRange == nil ? 0.05 : 0.14)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 7 days, time in range")
        .accessibilityValue(entry.days.map { day in
            "\(day.start.formatted(.dateTime.weekday(.wide))) \(day.inRange.map { "\(Int(($0 * 100).rounded())) percent" } ?? "no data")"
        }.joined(separator: ", "))
    }
}

// MARK: - Glucose weather

/// Today summed up as weather: sun for in range, clouds for highs, rain for lows.
struct WeatherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseWeather", provider: MosaicProvider()) { entry in
            WeatherWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.stats)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose Weather")
        .description("Today as weather: sun when in range, clouds for highs, rain for lows.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct WeatherWidgetView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: MosaicEntry

    var body: some View {
        let today = entry.days.last
        let weather = DayWeather.of(today?.slots ?? [], low: entry.low, high: entry.high)
        let percent = today?.inRange.map { L("\(Int(($0 * 100).rounded()))%") }
        Group {
            if family == .accessoryRectangular {
                HStack(spacing: 6) {
                    Image(systemName: weather.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 30))
                        .widgetAccentable()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(weather.title)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(percent.map { L("\($0) in range today") } ?? weather.caption)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: -1) {
                        Image(systemName: weather.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 20))
                            .widgetAccentable()
                        if let percent {
                            Text(percent)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Glucose weather: \(weather.title)")
        .accessibilityValue(percent.map { L("\($0) in range today") } ?? weather.caption)
    }
}
