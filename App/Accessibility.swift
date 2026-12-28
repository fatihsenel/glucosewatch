import SwiftUI

/// A fixed-size system font that still follows the watch's text size setting,
/// within limits: the small, dense watch layouts are built around these sizes,
/// so the growth is capped and big display numbers stay as they are.
struct ScaledFont: ViewModifier {
    let size: CGFloat
    var weight: Font.Weight = .regular
    var design: Font.Design = .default
    @Environment(\.dynamicTypeSize) private var typeSize

    static func factor(_ typeSize: DynamicTypeSize) -> CGFloat {
        // Never smaller than designed: small watches can default below .large.
        switch typeSize {
        case ...DynamicTypeSize.large: 1
        case .xLarge: 1.1
        case .xxLarge: 1.2
        default: 1.3 // xxxLarge and the accessibility sizes
        }
    }

    /// Sizes at or above this are display numbers; they already fill their space.
    static let displaySize: CGFloat = 26

    func body(content: Content) -> some View {
        let scaled = size >= Self.displaySize ? size : (size * Self.factor(typeSize)).rounded()
        content.font(.system(size: scaled, weight: weight, design: design))
    }
}

extension View {
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }

}

/// Sentences VoiceOver reads for the reading and the charts, which are
/// otherwise just shapes.
enum Spoken {
    static func range(_ mgdl: Double, low: Double, high: Double) -> String {
        switch GlucoseRange(mgdl, low: low, high: high) {
        case .low: L("below range")
        case .inRange: L("in range")
        case .high: L("above range")
        }
    }

    static func reading(_ snapshot: GlucoseSnapshot, unit: GlucoseUnit, now: Date) -> String {
        let r = snapshot.current
        let minutes = max(0, Int(now.timeIntervalSince(r.date) / 60))
        let age = minutes == 0 ? L("just now") : plural(minutes, "1 minute ago", "\(minutes) minutes ago")
        if snapshot.isStale(at: now) {
            return L("Signal lost. Last reading \(unit.format(r.mgdl)) \(unit.label), \(age)")
        }
        return L("Glucose \(unit.format(r.mgdl)) \(unit.label), \(r.trend.spoken), ")
            + "\(range(r.mgdl, low: snapshot.targetLow, high: snapshot.targetHigh)), \(age)"
    }

    /// "Last 3 hours: from 140 to 112 mg/dL, lowest 98, highest 160, 85% in range."
    static func chart(_ points: [GlucoseReading], hours: Int, unit: GlucoseUnit, low: Double, high: Double) -> String {
        guard let first = points.first, let last = points.last,
              let min = points.min(by: { $0.mgdl < $1.mgdl }),
              let max = points.max(by: { $0.mgdl < $1.mgdl }) else {
            return L("No readings in the last \(hours) hours")
        }
        let inRange = points.filter { $0.mgdl >= low && $0.mgdl <= high }.count * 100 / points.count
        return L("Last \(hours) hours: from \(unit.format(first.mgdl)) to \(unit.format(last.mgdl)) \(unit.label). ")
            + L("Lowest \(unit.format(min.mgdl)) at \(time(min.date)), highest \(unit.format(max.mgdl)) at \(time(max.date)). ")
            + L("\(inRange) percent in range.")
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

extension Spoken {
    /// Typical day from the AGP bins: highest and lowest median and when.
    static func pattern(_ bins: [AGPBin], unit: GlucoseUnit) -> String {
        guard let top = bins.max(by: { $0.p50 < $1.p50 }),
              let bottom = bins.min(by: { $0.p50 < $1.p50 }) else { return L("Not enough readings yet") }
        func hour(_ h: Double) -> String {
            let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(h * 3600)
            return date.formatted(date: .omitted, time: .shortened)
        }
        var text = L("Typically highest around \(hour(top.hour)), \(unit.format(top.p50)) \(unit.label). ")
            + L("Lowest around \(hour(bottom.hour)), \(unit.format(bottom.p50)).")
        if let risky = bins.filter({ $0.lowShare >= 0.1 }).max(by: { $0.lowShare < $1.lowShare }) {
            text += L(" Lows most often around \(hour(risky.hour)).")
        }
        return text
    }
}
