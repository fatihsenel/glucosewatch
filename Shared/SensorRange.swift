import Foundation

/// Time in range per sensor, to see whether some sensors read worse than others.
enum SensorRange {
    /// A sensor needs a day of 15-minute slots before its share means much.
    static let minimumSlots = 96

    /// Keyed by each bar's start. Uses the 15-minute archive, which reaches
    /// back 90 days, so older sensors in the log still get a share.
    static func shares(_ bars: [SensorLog.Bar], slots: [GlucoseReading],
                       low: Double, high: Double) -> [Date: [GlucoseRange: Double]] {
        var result: [Date: [GlucoseRange: Double]] = [:]
        for bar in bars {
            let inside = slots.filter { $0.date >= bar.start && $0.date < bar.end }
            guard inside.count >= minimumSlots else { continue }
            var counts: [GlucoseRange: Int] = [:]
            for r in inside { counts[GlucoseRange(r.mgdl, low: low, high: high), default: 0] += 1 }
            let n = Double(inside.count)
            result[bar.start] = counts.mapValues { Double($0) / n }
        }
        return result
    }
}
