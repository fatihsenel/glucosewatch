import Foundation

/// Stretches of readings in range with no missing data inside them, for the
/// "in range for 5h 40m" streak on Stats.
enum InRangeRun {
    struct Run: Equatable {
        let start: Date
        let end: Date
        var length: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Every in-range stretch, oldest first. A reading out of range or a gap
    /// longer than `ReadingGaps.breakAfter` ends a stretch.
    static func runs(_ readings: [GlucoseReading], low: Double, high: Double) -> [Run] {
        var result: [Run] = []
        var start: Date?
        var last: Date?
        for r in readings.sorted(by: { $0.date < $1.date }) {
            let inRange = GlucoseRange(r.mgdl, low: low, high: high) == .inRange
            if let s = start, let l = last, inRange, r.date.timeIntervalSince(l) <= ReadingGaps.breakAfter {
                start = s
            } else {
                if let s = start, let l = last { result.append(Run(start: s, end: l)) }
                start = inRange ? r.date : nil
            }
            last = inRange ? r.date : nil
        }
        if let s = start, let l = last { result.append(Run(start: s, end: l)) }
        return result
    }

    /// The stretch still going now: the latest reading is in range and not stale.
    static func current(_ readings: [GlucoseReading], low: Double, high: Double, now: Date) -> Run? {
        guard let latest = readings.max(by: { $0.date < $1.date }),
              now.timeIntervalSince(latest.date) <= GlucoseSnapshot.staleAfter,
              let run = runs(readings, low: low, high: high).last,
              run.end == latest.date else { return nil }
        return run
    }

    /// Today's longest stretch, counting only the part since midnight.
    static func bestToday(_ readings: [GlucoseReading], low: Double, high: Double, now: Date,
                          calendar: Calendar = .current) -> TimeInterval {
        let midnight = calendar.startOfDay(for: now)
        return runs(readings, low: low, high: high)
            .filter { $0.end > midnight }
            .map { $0.end.timeIntervalSince(max($0.start, midnight)) }
            .max() ?? 0
    }

    /// "5h 40m", "45m".
    static func format(_ length: TimeInterval) -> String {
        let minutes = Int(length / 60)
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
