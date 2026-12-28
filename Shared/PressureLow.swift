import Foundation

/// Night lows that drop fast and bounce straight back, with nothing logged to
/// treat them: most often from lying on the sensor ("compression lows").
///
/// Only for looking back: the night report, the rings and the alert review
/// count them separately instead of as lows. Alerts never use this, since a
/// pressure low can't be told from a real one until it has bounced. Anything
/// treated, slow, long or outside the night stays a real low.
enum PressureLow {
    struct Episode: Equatable, Sendable {
        /// First and last reading under the low limit.
        let start: Date
        let end: Date
        let lowest: Double

        /// Readings and alerts this close to it belong to it.
        func contains(_ date: Date) -> Bool {
            date >= start.addingTimeInterval(-margin) && date <= end.addingTimeInterval(margin)
        }
    }

    /// Longest time under the limit (first to last low reading).
    static let maxLength: TimeInterval = 45 * 60
    /// Readings further apart than this split a low.
    static let maxGap: TimeInterval = 20 * 60
    /// Where it was before: a reading this long before the first low one.
    static let baselineFrom: TimeInterval = 35 * 60
    static let baselineTo: TimeInterval = 5 * 60
    /// How far it has to fall, and how fast (mg/dL per minute) to get there.
    static let minDrop = 30.0
    static let minFallRate = 1.5
    /// It has to come back to within `bounceMargin` of where it was, this soon.
    static let bounceWithin: TimeInterval = 45 * 60
    static let bounceMargin = 20.0
    /// Carbs logged from this long before it make it a treated (real) low.
    static let treatedBefore: TimeInterval = 15 * 60
    static let margin: TimeInterval = 5 * 60

    /// Night hours or sleep from Health.
    static func isNight(_ date: Date) -> Bool {
        AlertLimits.isNight(date) || SleepLog.sleeps.contains { $0.contains(date) }
    }

    static func episodes(_ readings: [GlucoseReading], low: Double, events: [LoggedEvent],
                         isNight: (Date) -> Bool = isNight) -> [Episode] {
        let sorted = readings.sorted { $0.date < $1.date }
        var result: [Episode] = []
        var i = 0
        while i < sorted.count {
            guard sorted[i].mgdl < low else { i += 1; continue }
            // The run of low readings starting here.
            var j = i
            while j + 1 < sorted.count, sorted[j + 1].mgdl < low,
                  sorted[j + 1].date.timeIntervalSince(sorted[j].date) <= maxGap { j += 1 }
            let run = sorted[i...j]
            defer { i = j + 1 }
            let first = run.first!, last = run.last!
            let lowest = run.map(\.mgdl).min()!
            guard isNight(first.date), last.date.timeIntervalSince(first.date) <= maxLength else { continue }

            // A clear, fast drop from a normal level…
            guard let before = sorted[..<i].last(where: {
                      let ahead = first.date.timeIntervalSince($0.date)
                      return ahead >= baselineTo && ahead <= baselineFrom
                  }),
                  before.mgdl >= low + 15, before.mgdl - lowest >= minDrop,
                  (before.mgdl - first.mgdl) / (first.date.timeIntervalSince(before.date) / 60) >= minFallRate
            else { continue }

            // …straight back to about where it was…
            guard sorted[(j + 1)...].contains(where: {
                $0.date.timeIntervalSince(last.date) <= bounceWithin && $0.mgdl >= before.mgdl - bounceMargin
                    && $0.mgdl >= low + 10
            }) else { continue }

            // …with nothing eaten to fix it.
            let from = first.date.addingTimeInterval(-treatedBefore), to = last.date.addingTimeInterval(bounceWithin)
            guard !events.contains(where: { $0.kind == .meal && $0.date >= from && $0.date <= to }) else { continue }

            result.append(Episode(start: first.date, end: last.date, lowest: lowest))
        }
        return result
    }

    /// "1 likely pressure low (52 at 03:10) left out: a fast drop straight back up."
    static func note(_ episodes: [Episode], unit: GlucoseUnit) -> String {
        guard let first = episodes.first else { return "" }
        let what = episodes.count == 1
            ? L("1 likely pressure low (\(unit.format(first.lowest)) at \(first.start.formatted(date: .omitted, time: .shortened)))")
            : L("\(episodes.count) likely pressure lows")
        return what + L(" left out: a fast drop and straight back up, often from lying on the sensor.")
    }

    /// The readings with the low ones of each pressure low left out (the
    /// readings around it stay, so no gap opens up).
    static func removing(_ episodes: [Episode], from readings: [GlucoseReading]) -> [GlucoseReading] {
        guard !episodes.isEmpty else { return readings }
        return readings.filter { r in !episodes.contains { r.date >= $0.start && r.date <= $0.end } }
    }
}
