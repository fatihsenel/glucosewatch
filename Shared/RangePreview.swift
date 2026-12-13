import Foundation

/// The live preview above the target range steppers: the last day of readings
/// and how much of it a range would count as in range.
enum RangePreview {
    static let window: TimeInterval = 24 * 3600

    /// The last `window` of readings, averaged into 15-minute slots so the
    /// densely polled stretches don't count more than the rest.
    static func readings(_ history: [GlucoseReading], now: Date) -> [GlucoseReading] {
        let from = now.addingTimeInterval(-window)
        return GlucoseStats.bucketed(history.filter { $0.date >= from && $0.date <= now })
    }

    /// Share (0…1) of `readings` within `low`…`high`, limits included; nil
    /// with too little data to mean anything.
    static func inRangeShare(_ readings: [GlucoseReading], low: Double, high: Double) -> Double? {
        guard readings.count >= 4 else { return nil }
        let inside = readings.filter { $0.mgdl >= low && $0.mgdl <= high }.count
        return Double(inside) / Double(readings.count)
    }
}

/// The small picture that fills as an amount is picked when logging.
enum EntryFill {
    /// Carbs as sugar cubes of 10 g, with a half cube for a leftover 5 g.
    static let gramsPerCube = 10.0
    static let maxCubes = 25

    static func cubes(grams: Double) -> (full: Int, half: Bool) {
        let g = max(0, grams)
        let full = min(maxCubes, Int(g / gramsPerCube))
        let half = full < maxCubes && g - Double(full) * gramsPerCube >= gramsPerCube / 2
        return (full, half)
    }

    /// Insulin as a pen that holds `penUnits`; how full it is, 0…1.
    static let penUnits = 40.0

    static func penFill(units: Double) -> Double {
        min(1, max(0, units / penUnits))
    }
}
