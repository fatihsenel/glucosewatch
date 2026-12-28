import SwiftUI

extension SpeedDial.Zone {
    var color: Color {
        switch self {
        case .fallingFast: GlucoseRange.low.color
        case .falling: .orange
        case .steady: GlucoseRange.inRange.color
        case .rising: .yellow
        case .risingFast: GlucoseRange.high.color
        }
    }

    var symbol: String {
        switch self {
        case .fallingFast: "arrow.down"
        case .falling: "arrow.down.right"
        case .steady: "arrow.right"
        case .rising: "arrow.up.right"
        case .risingFast: "arrow.up"
        }
    }
}

/// How fast glucose is changing, on a speedometer: falling fast on the left,
/// steady at the top, rising fast on the right.
struct SpeedDialView: View {
    @EnvironmentObject private var store: GlucoseStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                if let snapshot = store.snapshot,
                   let reading = SpeedDial.reading(snapshot, recent: Array(store.timeline.suffix(30)), now: context.date) {
                    content(snapshot, reading)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "gauge.with.needle")
                            .scaledFont(size: 26)
                            .foregroundStyle(.secondary)
                        Text("No recent reading to measure.")
                            .scaledFont(size: 12, weight: .semibold)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            }
        }
        .pageTitle(L("Speed"), icon: "gauge.with.needle.fill", color: .teal, back: true)
    }

    private func content(_ snapshot: GlucoseSnapshot, _ r: SpeedDial.Reading) -> some View {
        let unit = store.unit
        let zone = r.zone
        let ahead = snapshot.current.mgdl + r.in15
        return VStack(spacing: 8) {
            VStack(spacing: 2) {
                SpeedGauge(position: r.position, zone: zone)
                    .frame(height: 84)
                    .padding(.horizontal, 8)
                Text(SpeedDial.format(r.rate, unit: unit))
                    .scaledFont(size: 30, weight: .heavy, design: .rounded)
                    .foregroundStyle(zone.color.gradient)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: r.rate))
                Text(SpeedDial.unitLabel(unit))
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
                Label(zone.label, systemImage: zone.symbol)
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .foregroundStyle(zone.color)
                    .padding(.top, 2)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(zone.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .cardSurface()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Speed")
            .accessibilityValue("\(zone.label), \(SpeedDial.format(r.rate, unit: unit)) \(unit.label) per minute")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.teal)
                    Text("At this speed")
                        .scaledFont(size: 13, weight: .bold, design: .rounded)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text((r.in15 >= 0 ? "+" : "−") + unit.format(abs(r.in15)))
                        .scaledFont(size: 20, weight: .heavy, design: .rounded)
                        .foregroundStyle(zone.color)
                    Text("in 15 min, to about \(unit.format(max(ahead, 40)))")
                        .scaledFont(size: 11, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                Text(r.measured ? "Measured over the last 15 min of readings. Speeds rarely stay the same for long."
                                : "Taken from the sensor's arrow: too few readings to measure it.")
                    .scaledFont(size: 10)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            HStack(spacing: 6) {
                ForEach(SpeedDial.Zone.allCases, id: \.self) { z in
                    VStack(spacing: 2) {
                        Capsule().fill(z.color.opacity(z == zone ? 1 : 0.35)).frame(height: 4)
                        Image(systemName: z.symbol)
                            .scaledFont(size: 9, weight: .bold)
                            .foregroundStyle(z == zone ? z.color : .secondary)
                    }
                }
            }
            .padding(.horizontal, 6)
            .accessibilityHidden(true)
            Text(unit == .mgdl ? "Steady is within 1 mg/dL a minute; fast is over 2."
                               : "Steady is within 0.06 mmol/L a minute; fast is over 0.11.")
                .scaledFont(size: 9)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 2)
    }
}

/// A half-circle dial with the five zones and a needle.
struct SpeedGauge: View {
    /// 0 left, 1 right.
    let position: Double
    let zone: SpeedDial.Zone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height * 2 - 8)
            let line: CGFloat = 9
            ZStack {
                ForEach(SpeedDial.Zone.allCases, id: \.self) { z in
                    let (a, b) = z.bounds
                    let from = (a + SpeedDial.limit) / (2 * SpeedDial.limit)
                    let to = (b + SpeedDial.limit) / (2 * SpeedDial.limit)
                    Circle()
                        .trim(from: 0.5 + from * 0.5 + 0.004, to: 0.5 + to * 0.5 - 0.004)
                        .stroke(z.color.opacity(z == zone ? 1 : 0.3), style: StrokeStyle(lineWidth: line, lineCap: .butt))
                        .padding(line / 2)
                }
                // Needle from the centre.
                Capsule()
                    .fill(.white)
                    .frame(width: 3.5, height: d / 2 - line - 4)
                    .offset(y: -(d / 2 - line - 4) / 2)
                    .rotationEffect(.degrees((position - 0.5) * 180))
                    .shadow(color: zone.color.opacity(0.8), radius: 4)
                    .animation(reduceMotion ? nil : .spring(duration: 0.8, bounce: 0.35), value: position)
                Circle().fill(.white).frame(width: 10, height: 10)
            }
            .frame(width: d, height: d)
            .frame(width: geo.size.width, height: d / 2 + 6, alignment: .top)
            .clipped()
        }
    }
}
