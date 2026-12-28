import SwiftUI
import WidgetKit

// MARK: - Reading time

/// Only how fresh the data is: a dot and the age of the newest reading. The dot
/// is green while readings arrive, yellow once one is late and orange when they
/// stop, so an outage shows at a glance without reading a number.
struct ReadingTimeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseReadingTime", provider: GlucoseProvider()) { entry in
            ReadingTimeView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.signal)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Reading Time")
        .description("How fresh the latest reading is. Turns yellow when a reading is late and orange when readings stop.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

struct ReadingTimeView: View {
    let entry: GlucoseEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot {
            let state = SignalCheck.state(s, now: entry.date)
            let tint = Self.color(state)
            switch family {
            case .accessoryInline:
                Label {
                    ReadingAgeText(date: s.current.date)
                } icon: {
                    Image(systemName: state.isOK ? "circle.fill" : SignalCheck.State.icon)
                }
            case .accessoryCorner:
                Image(systemName: state.isOK ? "dot.radiowaves.left.and.right" : SignalCheck.State.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .widgetAccentable()
                    .widgetLabel {
                        ReadingAgeText(date: s.current.date)
                            .foregroundStyle(tint)
                    }
            default:
                circular(s, state: state, tint: tint)
            }
        } else {
            switch family {
            case .accessoryInline: Text("No reading yet")
            default: Text("--").font(.system(size: 16, weight: .bold, design: .rounded))
            }
        }
    }

    private func circular(_ s: GlucoseSnapshot, state: SignalCheck.State, tint: Color) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .stroke(tint.opacity(state.isOK ? 0.35 : 0.8),
                        style: StrokeStyle(lineWidth: 2.5, dash: state.isOK ? [] : [3, 3]))
                .padding(2)
            VStack(spacing: 1) {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
                    .widgetAccentable()
                ReadingAgeText(date: s.current.date)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 6)
                    .foregroundStyle(state.isOK ? .primary : tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading time")
        .accessibilityValue(state.isOK ? L("Readings arriving") : state.label)
    }

    static func color(_ state: SignalCheck.State) -> Color {
        state.isOK ? ColorTheme.current.color(.inRange) : state.color
    }
}

// MARK: - Speed

/// How fast glucose is changing, as a speedometer: a gauge from falling fast
/// to rising fast, with the rate per minute in the middle.
struct SpeedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseSpeed", provider: GlucoseProvider()) { entry in
            SpeedWidgetView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.speed)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Speed")
        .description("How fast glucose is rising or falling, per minute, on a dial.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

struct SpeedWidgetView: View {
    let entry: GlucoseEntry
    @Environment(\.widgetFamily) private var family

    private static let zones = Gradient(colors: [.red, .orange, .green, .yellow, .orange])

    var body: some View {
        let reading = entry.snapshot.flatMap { SpeedDial.reading($0, recent: $0.history, now: entry.date) }
        let text = reading.map { SpeedDial.format($0.rate, unit: entry.unit) } ?? "--"
        switch family {
        case .accessoryInline:
            if let reading {
                Text("\(text) \(SpeedDial.unitLabel(entry.unit)) · \(reading.zone.label)")
            } else {
                Text("Speed --")
            }
        case .accessoryCorner:
            Text(text)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .widgetLabel {
                    Gauge(value: reading?.position ?? 0.5) { Text("Speed") }
                        .tint(Self.zones)
                }
        default:
            Gauge(value: reading?.position ?? 0.5) {
                Image(systemName: "gauge.with.needle")
            } currentValueLabel: {
                Text(text)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
            } minimumValueLabel: {
                Image(systemName: "arrow.down").font(.system(size: 7, weight: .bold))
            } maximumValueLabel: {
                Image(systemName: "arrow.up").font(.system(size: 7, weight: .bold))
            }
            .gaugeStyle(.accessoryCircular)
            .tint(Self.zones)
            .opacity(reading == nil ? 0.5 : 1)
            .accessibilityLabel("Speed")
            .accessibilityValue(reading.map { "\($0.zone.label), \(text) per minute" } ?? "No recent reading")
        }
    }
}
