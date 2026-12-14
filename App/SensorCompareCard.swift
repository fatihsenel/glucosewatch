import SwiftUI

/// This sensor next to the last one over the same days from each start.
/// On the Stats page for the first days of a new sensor (`always` on the
/// Sensors page).
struct SensorCompareCard: View {
    @EnvironmentObject private var store: GlucoseStore
    /// 15-minute slots reaching back past the last sensor's start; nil while loading.
    let slots: [GlucoseReading]?
    var always = false

    var body: some View {
        if let snapshot = store.snapshot, let slots = Self.demoSlots ?? slots,
           let c = SensorComparison.compare(SensorComparison.log, slots: slots, low: snapshot.targetLow,
                                            high: snapshot.targetHigh, now: snapshot.current.date),
           always || snapshot.current.date.timeIntervalSince(c.current.start) <= SensorComparison.showFor {
            card(c)
        }
    }

    private func card(_ c: SensorComparison) -> some View {
        let unit = store.unit
        let tint = Color(red: 0.55, green: 0.8, blue: 1)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "sensor.fill").foregroundStyle(tint)
                Text("New sensor vs last")
                    .scaledFont(size: 13, weight: .bold, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Text(c.days < 1.5 ? "First day of each" : "First \(Int(c.days.rounded(.down))) days of each")
                .scaledFont(size: 10)
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 3) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text("Now").foregroundStyle(tint).gridColumnAlignment(.trailing)
                    Text("Last").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                }
                .scaledFont(size: 9, weight: .heavy)
                row("In range", "\(Int((c.current.inRange * 100).rounded()))%", "\(Int((c.previous.inRange * 100).rounded()))%")
                row("Average", unit.format(c.current.mean), unit.format(c.previous.mean))
                row("Lows", "\(c.current.lows)", "\(c.previous.lows)")
            }
            if abs(c.meanDifference) >= SensorComparison.notableMean {
                Text("Reading \(unit.format(abs(c.meanDifference))) \(unit.label) \(c.meanDifference > 0 ? "higher" : "lower") on average. If it doesn't match how you feel, a fingerstick can check.")
                    .scaledFont(size: 9)
                    .foregroundStyle(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
        .accessibilityElement(children: .combine)
    }

    private func row(_ name: String, _ now: String, _ last: String) -> some View {
        GridRow {
            Text(name).scaledFont(size: 11).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(now).scaledFont(size: 12, weight: .bold, design: .rounded).monospacedDigit()
            Text(last).scaledFont(size: 12, weight: .semibold, design: .rounded).monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private static var demoSlots: [GlucoseReading]? {
        #if DEBUG
        SensorComparison.demoSlots
        #else
        nil
        #endif
    }
}
