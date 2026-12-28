import SwiftUI
import WidgetKit

// MARK: - Sensor life

struct SensorEntry: TimelineEntry {
    let date: Date
    let sensor: SensorInfo?
}

/// Needs no network: the sensor's start comes from the last cached reading.
/// Hourly entries for a day; every 5 minutes while it warms up.
struct SensorProvider: TimelineProvider {
    func placeholder(in context: Context) -> SensorEntry {
        SensorEntry(date: .now, sensor: SensorInfo(activated: .now.addingTimeInterval(-5 * 86_400)))
    }

    func getSnapshot(in context: Context, completion: @escaping (SensorEntry) -> Void) {
        completion(SensorEntry(date: .now, sensor: ReadingCache.load()?.sensor ?? placeholder(in: context).sensor))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SensorEntry>) -> Void) {
        let sensor = ReadingCache.load()?.sensor
        let now = Date.now
        var moments: [Date] = []
        if let sensor, now < sensor.warmupEnds {
            moments = stride(from: 0.0, through: sensor.warmupEnds.timeIntervalSince(now), by: 5 * 60)
                .map { now.addingTimeInterval($0) }
            moments.append(sensor.warmupEnds.addingTimeInterval(1))
        } else {
            moments = (0..<24).map { now.addingTimeInterval(Double($0) * 3600) }
        }
        // The colour changes on the last day and when it ends: land exactly on those.
        if let sensor {
            for edge in [sensor.expires.addingTimeInterval(-86_400), sensor.expires]
            where edge > now && edge < moments.last! {
                moments.append(edge.addingTimeInterval(1))
            }
        }
        let entries = moments.sorted().map { SensorEntry(date: $0, sensor: sensor) }
        // A new sensor shows up through the app's refresh, which reloads all widgets.
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct SensorLifeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseSensorLife", provider: SensorProvider()) { entry in
            SensorLifeView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Sensor Life")
        .description("Days left on your sensor, with warm-up progress on a new one.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

/// What the ring and text show at one moment.
struct SensorLifeState {
    /// Ring fill: warm-up done so far, or life left.
    let fraction: Double
    let color: Color
    /// Big text, e.g. "9d", "14h", "38m".
    let value: String
    /// Small text under it.
    let caption: String
    let warming: Bool
    let ended: Bool

    init(_ sensor: SensorInfo, at now: Date) {
        switch sensor.status(at: now) {
        case .warmingUp(let left):
            fraction = 1 - left / (Double(sensor.warmupMinutes) * 60)
            color = .yellow
            value = L("\(max(1, Int((left / 60).rounded(.up))))m")
            caption = L("WARM")
            warming = true
            ended = false
        case .active(let left):
            fraction = left / (Double(sensor.lifetimeDays) * 86_400)
            let lastDay = left < 86_400
            color = lastDay ? ColorTheme.current.low : .green
            value = lastDay ? L("\(max(1, Int(left / 3600)))h") : L("\(Int(left / 86_400))d")
            caption = lastDay ? L("LAST DAY") : L("LEFT")
            warming = false
            ended = false
        case .expired:
            fraction = 0
            color = ColorTheme.current.low
            value = L("End")
            caption = L("REPLACE")
            warming = false
            ended = true
        }
    }

    var spoken: String {
        if warming { return L("Sensor warming up, \(value.dropLast()) minutes left") }
        if ended { return L("Sensor ended, replace it") }
        return L("Sensor, \(value) left")
    }
}

struct SensorLifeView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots, which run outside a watch face.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: SensorEntry

    var body: some View {
        if let sensor = entry.sensor {
            let state = SensorLifeState(sensor, at: entry.date)
            switch family {
            case .accessoryCorner:
                Image(systemName: state.ended ? "exclamationmark.circle.fill" : "sensor.tag.radiowaves.forward.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(state.color)
                    .widgetAccentable()
                    .widgetLabel {
                        if state.warming {
                            // Fills live while it warms, without waiting for an entry.
                            ProgressView(timerInterval: sensor.activated...sensor.warmupEnds, countsDown: false) {
                                EmptyView()
                            } currentValueLabel: { Text("Warm-up") }
                            .tint(state.color)
                        } else {
                            Gauge(value: state.fraction) { EmptyView() }
                                currentValueLabel: { Text(state.value) }
                                minimumValueLabel: { Text(state.ended ? "Replace" : "") }
                                maximumValueLabel: { Text(state.ended ? "" : "\(state.value) left") }
                                .tint(state.color)
                        }
                    }
                    .accessibilityLabel(state.spoken)
            default:
                SensorLifeDial(sensor: sensor, state: state)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.spoken)
            }
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "sensor.tag.radiowaves.forward")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("No sensor yet")
        }
    }
}

/// Full circle that empties over the sensor's life, with 14 day ticks.
/// While warming up it fills instead, and shows a live minutes countdown.
struct SensorLifeDial: View {
    let sensor: SensorInfo
    let state: SensorLifeState

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let line: CGFloat = 5
            ZStack {
                AccessoryWidgetBackground()
                Circle()
                    .stroke(.white.opacity(0.18), lineWidth: line)
                    .padding(line / 2 + 1)
                if state.warming {
                    ProgressView(timerInterval: sensor.activated...sensor.warmupEnds, countsDown: false) {
                        EmptyView()
                    } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(state.color)
                    .widgetAccentable()
                } else {
                    Circle()
                        .trim(from: 0, to: state.fraction)
                        .stroke(state.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(line / 2 + 1)
                        .widgetAccentable()
                    // One tick per day, cut into the ring.
                    ForEach(1..<sensor.lifetimeDays, id: \.self) { day in
                        Capsule()
                            .fill(.black)
                            .frame(width: 1.2, height: line + 1)
                            .offset(y: -(size / 2 - line / 2 - 1))
                            .rotationEffect(.degrees(Double(day) / Double(sensor.lifetimeDays) * 360))
                    }
                }
                VStack(spacing: -2) {
                    if state.warming {
                        Text(sensor.warmupEnds, style: .timer)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                    } else {
                        Text(state.value)
                            .font(.system(size: state.ended ? 15 : 19, weight: .bold, design: .rounded))
                    }
                    Text(state.caption)
                        .font(.system(size: 7, weight: .heavy, design: .rounded))
                        .opacity(0.75)
                }
                .foregroundStyle(state.color)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .widgetAccentable()
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}
