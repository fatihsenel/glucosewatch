import SwiftUI
import WidgetKit

// MARK: - Sensor problems, shared by the round and corner complications

extension SignalCheck.State {
    var isOK: Bool { self == .ok }
    static let icon = "antenna.radiowaves.left.and.right.slash"

    /// Yellow while late, orange once lost.
    var color: Color {
        switch self {
        case .ok: return .secondary
        case .late: return .yellow
        case .lost: return .orange
        }
    }

    /// For corner labels: "Late · 8 min", "No signal · 22 min".
    var label: String {
        switch self {
        case .ok: return ""
        case .late(let m, _): return L("Late · \(m) min")
        case .lost(let m, _): return L("No signal · \(m) min")
        }
    }

    /// Spoken after the reading.
    var spoken: String {
        switch self {
        case .ok: return ""
        case .late(let m, _): return L("Reading late, \(m) minutes old")
        case .lost(let m, _): return L("No sensor signal for \(m) minutes")
        }
    }
}

/// The trend arrow, or the no-signal icon when readings have stopped.
struct TrendOrSignal: View {
    let snapshot: GlucoseSnapshot
    let signal: SignalCheck.State
    var size: CGFloat = 10

    var body: some View {
        if signal.isOK {
            Image(systemName: snapshot.current.trend.symbolName)
                .font(.system(size: size, weight: .heavy))
        } else if case .lost(let minutes, _) = signal {
            // How long readings have been missing, counting up between reloads.
            HStack(spacing: 1) {
                Image(systemName: SignalCheck.State.icon)
                    .font(.system(size: size * 0.8, weight: .bold))
                Text(ReadingAge.outage(Double(minutes * 60)))
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(signal.color)
        } else {
            Image(systemName: SignalCheck.State.icon)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(signal.color)
        }
    }
}

/// Track style for round complications: solid normally, dashed and faint
/// while readings aren't arriving.
func trackStyle(_ signal: SignalCheck.State, line: CGFloat) -> StrokeStyle {
    signal.isOK ? StrokeStyle(lineWidth: line, lineCap: .round)
                : StrokeStyle(lineWidth: line, lineCap: .butt, dash: [2, 2.5])
}

// MARK: - Today clock (circular)

struct TodayClockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseTodayClock", provider: GlucoseProvider()) { entry in
            TodayClockView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.stats)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Today Clock")
        .description("Today around a 24-hour ring, coloured by range, with the reading in the middle.")
        .supportedFamilies([.accessoryCircular])
    }
}

/// Midnight at the top, noon at the bottom. Each quarter-hour since midnight
/// is coloured by range; the rest of the day is a faint track. A white tick
/// marks now.
struct TodayClockView: View {
    let entry: GlucoseEntry

    struct Run: Identifiable {
        var id: Double { from }
        let from: Double
        let to: Double
        let range: GlucoseRange
    }

    /// Back-to-back slots with the same range merged into one arc, so the
    /// widget draws a handful of shapes rather than 96.
    static func runs(_ slots: [GlucoseReading], low: Double, high: Double, midnight: Date) -> [Run] {
        let slot = 900.0
        var result: [Run] = []
        for r in slots.sorted(by: { $0.date < $1.date }) {
            let start = (r.date.timeIntervalSince(midnight) / slot).rounded(.down) * slot / 86_400
            let end = start + slot / 86_400
            let range = GlucoseRange(r.mgdl, low: low, high: high)
            if let last = result.last, last.range == range, abs(last.to - start) < 0.0001 {
                result[result.count - 1] = Run(from: last.from, to: end, range: range)
            } else {
                result.append(Run(from: start, to: min(end, 1), range: range))
            }
        }
        return result
    }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let s = entry.snapshot {
                let signal = SignalCheck.state(s, now: entry.date)
                let stale = s.isStale(at: entry.date)
                let tint: Color = stale ? .gray : s.widgetColor
                let midnight = Calendar.current.startOfDay(for: entry.date)
                let nowFraction = entry.date.timeIntervalSince(midnight) / 86_400
                let runs = Self.runs(entry.today, low: s.targetLow, high: s.targetHigh, midnight: midnight)
                GeometryReader { geo in
                    let size = min(geo.size.width, geo.size.height)
                    let line: CGFloat = 5
                    let radius = (size - line) / 2 - 0.5
                    ZStack {
                        ZStack {
                            Circle()
                                .stroke(.white.opacity(0.16), style: trackStyle(signal, line: line))
                            ForEach(runs) { run in
                                Circle()
                                    .trim(from: run.from, to: run.to)
                                    .stroke(ColorTheme.current.color(run.range),
                                            style: StrokeStyle(lineWidth: line, lineCap: .butt))
                            }
                            .widgetAccentable()
                        }
                        .padding(line / 2 + 0.5)
                        .rotationEffect(.degrees(-90))
                        // Now.
                        Capsule()
                            .fill(.white)
                            .frame(width: 2, height: line + 4)
                            .offset(y: -radius)
                            .rotationEffect(.degrees(nowFraction * 360))
                        VStack(spacing: -2) {
                            Text(entry.unit.format(s.current.mgdl))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .strikethrough(stale)
                                .foregroundStyle(tint)
                                .widgetAccentable()
                            TrendOrSignal(snapshot: s, signal: signal, size: 9)
                                .foregroundStyle(tint)
                        }
                        .padding(.horizontal, 9)
                    }
                    .frame(width: size, height: size)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Glucose \(entry.unit.format(s.current.mgdl))")
                .accessibilityValue(spoken(runs) + (signal.isOK ? "" : ". " + signal.spoken))
            } else {
                Image(systemName: "clock")
            }
        }
    }

    private func spoken(_ runs: [Run]) -> String {
        let total = runs.map { $0.to - $0.from }.reduce(0, +)
        guard total > 0 else { return "" }
        let inRange = runs.filter { $0.range == .inRange }.map { $0.to - $0.from }.reduce(0, +)
        return L("\(Int((inRange / total * 100).rounded())) percent in range today")
    }
}

// MARK: - Big number (Modular faces)

/// The reading as large as the slot allows, for Modular and other faces with
/// big rectangular slots: readable at a glance from arm's length.
struct BigNumberWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GlucoseBigNumber", provider: GlucoseProvider()) { entry in
            BigNumberView(entry: entry)
                .nightFace(entry.date)
                .widgetURL(DeepLink.hero)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Glucose Big Number")
        .description("Just the reading and its trend, as large as the face allows.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

struct BigNumberView: View {
    @Environment(\.widgetFamily) private var envFamily
    /// Set only by the complication screenshots.
    var familyOverride: WidgetFamily? = nil
    private var family: WidgetFamily { familyOverride ?? envFamily }
    let entry: GlucoseEntry

    var body: some View {
        if let s = entry.snapshot {
            let stale = s.isStale(at: entry.date)
            let signal = SignalCheck.state(s, now: entry.date)
            let tint: Color = stale ? .gray : s.widgetColor
            let value = entry.unit.format(s.current.mgdl)
            Group {
                if family == .accessoryCircular {
                    VStack(spacing: -4) {
                        number(value, size: 30, stale: stale, tint: tint)
                        TrendOrSignal(snapshot: s, signal: signal, size: 12)
                            .foregroundStyle(tint)
                    }
                    .padding(.horizontal, 3)
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        number(value, size: 58, stale: stale, tint: tint)
                            .layoutPriority(1)
                        VStack(alignment: .leading, spacing: 1) {
                            TrendOrSignal(snapshot: s, signal: signal, size: 22)
                                .foregroundStyle(tint)
                            Text(entry.unit.label)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                            if signal.isOK {
                                Text(s.current.date, style: .time)
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        // Never truncate the side: the number shrinks instead.
                        .fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Glucose \(value)")
            .accessibilityValue(signal.spoken)
        } else {
            Text("--")
                .font(.system(size: family == .accessoryCircular ? 26 : 44, weight: .bold, design: .rounded))
        }
    }

    private func number(_ value: String, size: CGFloat, stale: Bool, tint: Color) -> some View {
        Text(value)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .strikethrough(stale)
            .foregroundStyle(tint)
            .widgetAccentable()
    }
}
